"""Synthetic TestFlight gate and signature checks. No signing tools or credentials."""

import os
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from signing import Failure, approved_sha, cleanup, distribute, mode, validate_claims, validate_settings


class Gate(unittest.TestCase):
    main = dict(GITHUB_REPOSITORY='matthewyjiang/rho-mobile', GITHUB_REF='refs/heads/main',
                GITHUB_REF_PROTECTED='true', GITHUB_EVENT_NAME='workflow_dispatch', ENABLED='true', UPLOAD='true')
    export = dict(main, UPLOAD='false')

    def test_manual_protected_main_only(self):
        self.assertEqual(mode(self.main), 'upload')
        self.assertEqual(mode(self.export), 'export')
        for change in [dict(GITHUB_EVENT_NAME='push'), dict(GITHUB_EVENT_NAME='pull_request'),
                       dict(GITHUB_REPOSITORY='fork/rho-mobile'), dict(GITHUB_REF_PROTECTED='false'),
                       dict(GITHUB_REF='refs/tags/main'), dict(GITHUB_REF='refs/heads/feature'),
                       dict(UPLOAD='yes'), dict(ENABLED='')]:
            with self.subTest(change=change), self.assertRaises(Failure):
                mode(dict(self.main, **change))

    def test_protected_history(self):
        tip, ancestor, unmerged = 'a' * 40, 'b' * 40, 'c' * 40
        responses = {'branches/main': {'protected': True, 'commit': {'sha': tip}},
                     f'compare/{ancestor}...{tip}': {'merge_base_commit': {'sha': ancestor}},
                     f'compare/{unmerged}...{tip}': {'merge_base_commit': {'sha': ancestor}}}
        with patch('signing.rho_ui', responses.__getitem__):
            self.assertEqual(approved_sha(tip.upper()), tip)
            self.assertEqual(approved_sha(ancestor), ancestor)
            with self.assertRaises(Failure):
                approved_sha(unmerged)
            responses['branches/main']['protected'] = False
            with self.assertRaises(Failure):
                approved_sha(tip)

    def test_only_full_shas(self):
        with patch('signing.rho_ui', side_effect=AssertionError):
            for value in ('abc1234', 'main', 'refs/tags/v1', '$(id)', 'a' * 40 + '\n', 'a' * 39 + ';'):
                with self.subTest(value=value), self.assertRaises(Failure):
                    approved_sha(value)


class Distribution(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        key = self.work / 'fixture.p8'
        key.write_bytes(b'fixture')
        env = patch.dict(os.environ, Gate.main, clear=True, DEVELOPMENT_TEAM='fixture',
                         ASC_KEY_ID='KEY', ASC_ISSUER_ID='issuer', ASC_KEY_PATH=str(key))
        env.start()
        self.addCleanup(env.stop)
        self.ipa = self.work / 'export/rho.ipa'
        self.events = []

    def tool(self, reason, command, *args, cwd=None):
        self.events.append(command)
        if command == 'xcodebuild':
            options = plistlib.loads(args[args.index('-exportOptionsPlist') + 1].read_bytes())
            self.assertEqual(options['destination'], 'export')
            self.assertTrue(options['testFlightInternalTestingOnly'])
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

    def test_manual_export_never_uploads(self):
        with patch.dict(os.environ, Gate.export), patch('signing.run', self.tool), patch('signing.verify', self.check):
            distribute(self.work)
        self.assertEqual(self.events, ['xcodebuild', 'ditto', 'verified'])

    def test_bad_signature_blocks_delivery(self):
        with patch('signing.run', self.tool), patch('signing.verify', side_effect=Failure('signature')):
            with self.assertRaisesRegex(Failure, 'signature'):
                distribute(self.work)
        self.assertNotIn('xcrun', self.events)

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

    def test_failed_upload_propagates(self):
        def fail_delivery(reason, command, *args, **kwargs):
            self.tool(reason, command, *args, **kwargs)
            if command == 'xcrun':
                raise Failure(reason)

        with patch('signing.run', fail_delivery), patch('signing.verify', self.check):
            with self.assertRaisesRegex(Failure, 'upload failed'):
                distribute(self.work)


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
