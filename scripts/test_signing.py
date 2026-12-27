"""Synthetic TestFlight gate and signature checks. No signing tools or credentials."""

import os
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from signing import Failure, cleanup, distribute, mode, project, validate_claims, validate_settings


class Gate(unittest.TestCase):
    main = dict(GITHUB_REPOSITORY='matthewyjiang/rho-mobile', GITHUB_REF='refs/heads/main',
                GITHUB_REF_PROTECTED='true', GITHUB_EVENT_NAME='push', ENABLED='true')
    manual = dict(main, GITHUB_EVENT_NAME='workflow_dispatch', UPLOAD='false', TESTERS='false')

    def test_no_environment(self):
        for event in ('pull_request', 'pull_request_target', 'workflow_run'):
            self.assertEqual(mode(dict(self.main, GITHUB_EVENT_NAME=event)), 'skip')
        self.assertEqual(mode(dict(self.manual, GITHUB_REPOSITORY='fork/rho-mobile')), 'skip')
        self.assertEqual(mode(dict(self.main, ENABLED='')), 'skip')

    def test_main(self):
        self.assertEqual(mode(self.main), 'upload')
        self.assertEqual(mode(dict(self.manual, UPLOAD='true', TESTERS='true')), 'upload')
        self.assertEqual(mode(self.manual), 'export')
        for env in (self.manual, self.main):
            for change in [dict(GITHUB_REF_PROTECTED='false'), dict(GITHUB_REF='refs/tags/main'),
                           dict(GITHUB_REF='refs/heads/feat/push-app')]:
                with self.subTest(change=change), self.assertRaises(Failure):
                    mode(dict(env, **change))

    def test_app(self):
        self.assertEqual(project(self.manual), 'apple/Rho.xcodeproj')
        nsh = dict(self.manual, IOS_APP='nsh')
        self.assertEqual(project(nsh), 'nsh/ios/Rho.xcodeproj')
        self.assertEqual(mode(nsh), 'export')
        self.assertEqual(mode(dict(nsh, UPLOAD='true')), 'upload')
        for change in [dict(UPLOAD='true', TESTERS='true'), dict(TESTERS='true'),
                       dict(GITHUB_EVENT_NAME='push'), dict(IOS_APP='other')]:
            with self.subTest(change=change), self.assertRaises(Failure):
                mode(dict(nsh, **change))

    def test_invalid_inputs(self):
        for change in [dict(UPLOAD=''), dict(TESTERS='true'), dict(UPLOAD='yes'), dict(TESTERS=''), dict(ENABLED='')]:
            with self.subTest(change=change), self.assertRaises(Failure):
                mode(dict(self.manual, **change))


class Distribution(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        key = self.work / 'fixture.p8'
        key.write_bytes(b'fixture')
        self.output = self.work / 'output'
        env = patch.dict(os.environ, Gate.main, clear=True, DEVELOPMENT_TEAM='fixture',
                         ASC_KEY_ID='KEY', ASC_ISSUER_ID='issuer', ASC_KEY_PATH=str(key),
                         GITHUB_OUTPUT=str(self.output))
        env.start()
        self.addCleanup(env.stop)
        self.ipa = self.work / 'export/rho.ipa'
        self.events = []

    def tool(self, reason, command, *args, cwd=None):
        self.events.append(command)
        if command == 'xcodebuild':
            options = plistlib.loads(args[args.index('-exportOptionsPlist') + 1].read_bytes())
            self.assertEqual(options['destination'], 'export')
            self.ipa.parent.mkdir()
            self.ipa.write_bytes(b'one export')
        elif command == 'ditto':
            self.assertEqual(args[-2], self.ipa)
            (args[-1] / 'Payload/rho.app').mkdir(parents=True)
        elif command == 'xcrun':
            self.assertEqual(args, ('altool', '--upload-app', '-f', self.ipa, '-t', 'ios',
                                    '--api-key', 'KEY', '--api-issuer', 'issuer', '--wait'))
            self.assertEqual(self.ipa.read_bytes(), b'one export')
            self.assertEqual((cwd / 'private_keys/AuthKey_KEY.p8').read_bytes(), b'fixture')
        else:
            self.fail('unexpected command')

    def check(self, app, team, development):
        self.assertEqual(app, self.work / 'unpacked/Payload/rho.app')
        self.assertFalse(development)
        self.events.append('verified')

    def test_upload_verified_bytes_once(self):
        with patch('signing.run', self.tool), patch('signing.verify', self.check):
            distribute(self.work)
        self.assertEqual(self.events, ['xcodebuild', 'ditto', 'verified', 'xcrun'])
        self.assertEqual(self.output.read_text(), 'uploaded=true\n')

    def test_manual_export_never_uploads(self):
        with patch.dict(os.environ, Gate.manual), patch('signing.run', self.tool), patch('signing.verify', self.check):
            distribute(self.work)
        self.assertEqual(self.events, ['xcodebuild', 'ditto', 'verified'])
        self.assertFalse(self.output.exists())

    def test_nsh_internal_only(self):
        with patch.dict(os.environ, IOS_APP='nsh'):
            self.test_manual_export_never_uploads()
        options = plistlib.loads((self.work / 'ExportOptions.plist').read_bytes())
        self.assertTrue(options['testFlightInternalTestingOnly'])

    def test_nsh_upload_is_internal_only(self):
        with patch.dict(os.environ, Gate.manual, IOS_APP='nsh', UPLOAD='true'), \
                patch('signing.run', self.tool), patch('signing.verify', self.check):
            distribute(self.work)
        self.assertEqual(self.events, ['xcodebuild', 'ditto', 'verified', 'xcrun'])
        options = plistlib.loads((self.work / 'ExportOptions.plist').read_bytes())
        self.assertTrue(options['testFlightInternalTestingOnly'])

    def test_bad_signature_blocks_delivery(self):
        with patch('signing.run', self.tool), patch('signing.verify', side_effect=Failure('signature')):
            with self.assertRaisesRegex(Failure, 'signature'):
                distribute(self.work)
        self.assertNotIn('xcrun', self.events)
        self.assertFalse(self.output.exists())

    def test_changed_bytes(self):
        self.reject_change(lambda: self.ipa.write_bytes(b'not export'))

    def test_missing_ipa(self):
        self.reject_change(self.ipa.unlink)

    def test_ambiguous_ipa(self):
        self.reject_change(lambda: self.ipa.with_name('other.ipa').touch())

    def reject_change(self, mutate):
        with patch('signing.run', self.tool), patch('signing.verify', lambda *a, **kw: mutate()):
            with self.assertRaises(Failure):
                distribute(self.work)
        self.assertNotIn('xcrun', self.events)
        self.assertFalse(self.output.exists())

    def test_missing_output_prevents_upload(self):
        del os.environ['GITHUB_OUTPUT']
        with patch('signing.run', self.tool), patch('signing.verify', self.check):
            with self.assertRaisesRegex(Failure, 'GITHUB_OUTPUT'):
                distribute(self.work)
        self.assertNotIn('xcrun', self.events)

    def test_failed_upload_does_not_authorize_testers(self):
        def fail_delivery(reason, command, *args, **kwargs):
            self.tool(reason, command, *args, **kwargs)
            if command == 'xcrun':
                raise Failure(reason)

        with patch('signing.run', fail_delivery), patch('signing.verify', self.check):
            with self.assertRaisesRegex(Failure, 'upload failed'):
                distribute(self.work)
        self.assertEqual(self.output.read_text(), '')


class Signing(unittest.TestCase):
    def test_cleanup_owns_only_a_fresh_profile_directory(self):
        with tempfile.TemporaryDirectory() as root, patch.dict('os.environ', HOME=root):
            profiles = Path(root) / 'Library/Developer/Xcode/UserData/Provisioning Profiles'
            profiles.mkdir(parents=True)
            work = Path(root) / 'rho-signing'
            work.mkdir()
            existing = profiles / 'existing.mobileprovision'
            existing.touch()
            cleanup(work)
            self.assertTrue(existing.exists())
            existing.unlink()
            work.mkdir()
            (work / 'owns-profiles').touch()
            (profiles / 'supplied.mobileprovision').touch()
            (profiles / 'downloaded.mobileprovision').touch()
            cleanup(work)
            cleanup(work)
            self.assertFalse(list(profiles.glob('*.mobileprovision')))

    def test_both_release_targets_required(self):
        common = dict(CONFIGURATION='Release', PLATFORM_NAME='iphoneos', DEVELOPMENT_TEAM='fixture',
                      CODE_SIGN_STYLE='Automatic', CODE_SIGNING_ALLOWED='YES')
        app = dict(common, PRODUCT_BUNDLE_IDENTIFIER='com.matthewyjiang.rho',
                   CODE_SIGN_ENTITLEMENTS='Rho/Rho.entitlements', APS_ENVIRONMENT='development')
        extension = dict(common, PRODUCT_BUNDLE_IDENTIFIER='com.matthewyjiang.rho.notifications',
                         CODE_SIGN_ENTITLEMENTS='RhoNotifications/RhoNotifications.entitlements')
        rows = [dict(target='Rho', buildSettings=app), dict(target='RhoNotifications', buildSettings=extension)]
        validate_settings(rows, 'fixture')
        with self.assertRaises(Failure):
            validate_settings(rows[:1], 'fixture')
        extension['CODE_SIGNING_ALLOWED'] = 'NO'
        with self.assertRaises(Failure):
            validate_settings(rows, 'fixture')

    def test_stage_specific_claims_and_profile_authorization(self):
        shared = 'fixture.com.matthewyjiang.rho.shared'
        for development in (True, False):
            for target, suffix in [('Rho', ''), ('RhoNotifications', '.notifications')]:
                bundle = 'com.matthewyjiang.rho' + suffix
                own = 'fixture.' + bundle
                info = dict(CFBundleIdentifier=bundle, RhoKeychainAccessGroup=shared)
                signed = {'application-identifier': own, 'com.apple.developer.team-identifier': 'fixture',
                          'get-task-allow': development, 'keychain-access-groups': [own, shared]}
                if not suffix:
                    signed['aps-environment'] = 'development' if development else 'production'
                allowed = {**signed, 'keychain-access-groups': ['fixture.*']}
                profile = dict(TeamIdentifier=['fixture'], ApplicationIdentifierPrefix=['fixture'], Entitlements=allowed)
                args = target, 'fixture', info, signed, profile, development
                validate_claims(*args)
                invalid = [(signed, 'application-identifier', None), (profile, 'Entitlements', None),
                           (allowed, 'application-identifier', 'wrong'), (allowed, 'keychain-access-groups', None),
                           (info, 'CFBundleIdentifier', 'wrong'), (info, 'RhoKeychainAccessGroup', 'wrong'),
                           (profile, 'ApplicationIdentifierPrefix', ['other']), (allowed, 'keychain-access-groups', [own]),
                           (signed, 'keychain-access-groups', [shared, own]), (signed, 'keychain-access-groups', [own]),
                           (signed, 'get-task-allow', not development)]
                if not suffix:
                    for claims in (signed, allowed):
                        invalid.append((claims, 'aps-environment', 'production' if development else 'development'))
                        invalid.append((claims, 'aps-environment', None))
                for claims, key, bad in invalid:
                    old = claims.pop(key)
                    if bad is not None:
                        claims[key] = bad
                    with self.subTest(target=target, key=key, development=development), self.assertRaises(Failure) as error:
                        validate_claims(*args)
                    self.assertNotIn('fixture', str(error.exception))
                    claims[key] = old


if __name__ == '__main__':
    unittest.main()
