"""Synthetic TestFlight gate and signature checks. No signing tools or credentials."""

import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from signing import Failure, cleanup, mode, validate_claims, validate_settings


class Gate(unittest.TestCase):
    main = dict(GITHUB_REPOSITORY='matthewyjiang/rho-mobile', GITHUB_REF='refs/heads/main',
                GITHUB_REF_PROTECTED='true', GITHUB_EVENT_NAME='push', ENABLED='true')
    proof = dict(main, GITHUB_REF='refs/heads/feat/push-app', GITHUB_EVENT_NAME='workflow_dispatch',
                 UPLOAD='false', TESTERS='false', PROOF_SHA='a' * 40, GITHUB_SHA='a' * 40)

    def test_no_environment(self):
        for event in ('pull_request', 'pull_request_target'):
            self.assertEqual(mode(dict(self.main, GITHUB_EVENT_NAME=event)), 'skip')
        self.assertEqual(mode(dict(self.proof, GITHUB_REPOSITORY='fork/rho-mobile')), 'skip')
        self.assertEqual(mode(dict(self.main, ENABLED='')), 'skip')

    def test_main(self):
        self.assertEqual(mode(self.main), 'upload')
        manual = dict(self.main, GITHUB_EVENT_NAME='workflow_dispatch')
        self.assertEqual(mode(dict(manual, UPLOAD='true')), 'upload')
        self.assertEqual(mode(dict(manual, UPLOAD='false')), 'export')
        for env in (manual, self.main):
            with self.assertRaises(Failure):
                mode(dict(env, GITHUB_REF_PROTECTED='false'))

    def test_export_only(self):
        self.assertEqual(mode(self.proof), 'export')
        for key, value in [('TESTERS', 'true'), ('UPLOAD', 'true'), ('UPLOAD', ''), ('PROOF_SHA', ''),
                           ('GITHUB_SHA', 'b' * 40), ('GITHUB_EVENT_NAME', 'push'),
                           ('GITHUB_REF', 'refs/tags/feat/push-app'), ('GITHUB_REF', 'refs/heads/other')]:
            with self.subTest(key=key), self.assertRaises(Failure):
                mode(dict(self.proof, **{key: value}))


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
                invalid = [(info, 'CFBundleIdentifier', 'wrong'), (info, 'RhoKeychainAccessGroup', 'wrong'),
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
