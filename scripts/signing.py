"""TestFlight on a disposable Mac. Only fixed diagnostics may leave this process."""

import base64
import hashlib
import json
import os
import plistlib
import re
import secrets
import shlex
import shutil
import subprocess
import sys
from contextlib import ExitStack
from pathlib import Path

APP = 'com.matthewyjiang.rho'
TARGETS = {'Rho': APP, 'RhoNotifications': APP + '.notifications'}


class Failure(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise Failure(reason)


def setting(name):
    value = os.getenv(name)
    require(value, 'missing ' + name)
    return value


def run(reason, *args):
    result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True)
    require(result.returncode == 0, reason)
    return result.stdout


def mode(env):
    event = env['GITHUB_EVENT_NAME']
    ref = env['GITHUB_REF']
    if env['GITHUB_REPOSITORY'] != 'matthewyjiang/rho-mobile' or event not in ('push', 'workflow_dispatch'):
        return 'skip'
    if ref == 'refs/heads/main':
        if event == 'push' and not env.get('ENABLED'):
            return 'skip'
        require(env.get('ENABLED') == 'true' and env.get('GITHUB_REF_PROTECTED') == 'true',
                'main signing requires confirmed branch protection and setup')
        return 'upload' if event == 'push' or env.get('UPLOAD') == 'true' else 'export'
    require(event == 'workflow_dispatch' and ref == 'refs/heads/feat/push-app' and
            env.get('UPLOAD') == env.get('TESTERS') == 'false' and
            env.get('PROOF_SHA') == env['GITHUB_SHA'] and re.fullmatch('[0-9a-f]{40}', env['GITHUB_SHA']),
            'expected reviewed proof revision with upload and testers off')
    return 'export'


def validate_settings(rows, team):
    settings = {row['target']: row['buildSettings'] for row in rows}
    for target, bundle_id in TARGETS.items():
        values = settings.get(target, {})
        expected = {'CONFIGURATION': 'Release', 'PLATFORM_NAME': 'iphoneos',
                    'PRODUCT_BUNDLE_IDENTIFIER': bundle_id, 'DEVELOPMENT_TEAM': team,
                    'CODE_SIGN_ENTITLEMENTS': f'{target}/{target}.entitlements',
                    'CODE_SIGN_STYLE': 'Automatic', 'CODE_SIGNING_ALLOWED': 'YES'}
        if target == 'Rho':
            expected['APS_ENVIRONMENT'] = 'development'
        for key, value in expected.items():
            require(values.get(key) == value, f'{target}: incorrect Release setting {key}')


def validate_claims(target, team, info, signed, profile, development):
    bundle_id = TARGETS[target]
    own = f'{team}.{bundle_id}'
    shared = f'{team}.{APP}.shared'
    allowed = profile['Entitlements']
    require(info.get('CFBundleIdentifier') == bundle_id, f'{target}: incorrect bundle ID')
    require(info.get('RhoKeychainAccessGroup') == shared, f'{target}: incorrect runtime group')
    require(profile.get('ApplicationIdentifierPrefix') == [team] and profile.get('TeamIdentifier') == [team],
            f'{target}: profile prefix or team mismatch')
    for label, claims in [('signature', signed), ('profile', allowed)]:
        require(claims.get('application-identifier') == own and claims.get('com.apple.developer.team-identifier') == team,
                f'{target}: incorrect {label} application or team identifier')
        require(claims.get('get-task-allow', False) is development, f'{target}: wrong {label} signing mode')
        if target == 'Rho':
            require('aps-environment' in claims, f'{target}: {label} missing APS')
            require(claims['aps-environment'] == ('development' if development else 'production'),
                    f'{target}: incorrect {label} APS environment')
    require(signed.get('keychain-access-groups') == [own, shared],
            f'{target}: incorrect signed default or shared group')
    groups = allowed.get('keychain-access-groups')
    require(isinstance(groups, list) and all(group in groups or f'{team}.*' in groups for group in (own, shared)),
            f'{target}: profile does not authorize both groups')


def profile_at(path, target):
    return plistlib.loads(run(f'{target}: unreadable profile', 'security', 'cms', '-D', '-i', path))


def verify(app, team, development):
    stage = 'development archive' if development else 'distribution IPA'
    for target, bundle in [('Rho', app), ('RhoNotifications', app / 'PlugIns/RhoNotifications.appex')]:
        run(f'{target}: invalid signature', 'codesign', '--verify', '--strict', bundle)
        raw = run(f'{target}: unreadable signature', 'codesign', '-d', '--entitlements', '-', '--xml', bundle)
        require(raw.strip(), f'{target}: no signed entitlements')
        try:
            signed = plistlib.loads(raw)
        except Exception:
            raise Failure(f'{target}: malformed signed entitlements') from None
        info = plistlib.loads((bundle / 'Info.plist').read_bytes())
        profile = profile_at(bundle / 'embedded.mobileprovision', target)
        validate_claims(target, team, info, signed, profile, development)
        message = f'{stage}: {TARGETS[target]} signature, profile and groups verified'
        if target == 'Rho':
            message += '; APS development' if development else '; APS production'
        print(message)
        with open(setting('GITHUB_STEP_SUMMARY'), 'a') as summary:
            print('- ' + message, file=summary)


def profile_directory():
    return Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles'


def install(work):
    keychain = work / 'signing.keychain-db'
    password = secrets.token_hex()
    p12 = work / 'development.p12'
    p12.write_bytes(base64.b64decode(os.environ.pop('IOS_DEVELOPMENT_P12_BASE64'), validate=True))
    previous = run('cannot read keychain search list', 'security', 'list-keychains', '-d', 'user')
    (work / 'search-list').write_bytes(previous)
    run('cannot create temporary keychain', 'security', 'create-keychain', '-p', password, keychain)
    run('cannot isolate keychain', 'security', 'list-keychains', '-d', 'user', '-s', keychain)
    run('cannot unlock keychain', 'security', 'unlock-keychain', '-p', password, keychain)
    run('cannot import development identity', 'security', 'import', p12, '-k', keychain,
        '-P', os.environ.pop('IOS_DEVELOPMENT_P12_PASSWORD'), '-T', '/usr/bin/codesign')
    p12.unlink()
    run('cannot enable signing', 'security', 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:',
        '-s', '-k', password, keychain)
    identities = run('cannot check identity', 'security', 'find-identity', '-v', '-p', 'codesigning', keychain)
    matches = re.findall(rb'\d+\) ([\dA-F]{40}) "([^"]*)"', identities)
    require(len(matches) == 1 and matches[0][1].startswith(b'Apple Development:'),
            'expected one valid Apple Development identity')
    profiles = profile_directory()
    profiles.mkdir(parents=True, exist_ok=True)
    require(not any(profiles.iterdir()), 'expected a fresh Xcode profile directory')
    # Distribution may install additional profiles on this disposable runner.
    (work / 'owns-profiles').touch()
    for target, name in [('Rho', 'IOS_APP_PROFILE_BASE64'), ('RhoNotifications', 'IOS_NSE_PROFILE_BASE64')]:
        source = work / (target + '.mobileprovision')
        source.write_bytes(base64.b64decode(os.environ.pop(name), validate=True))
        profile = profile_at(source, target)
        require(profile.get('ProvisionedDevices') and any(
            hashlib.sha1(cert).hexdigest().upper().encode() == matches[0][0] for cert in profile['DeveloperCertificates']
        ), f'{target}: development profile does not match identity or devices')
        uuid = profile['UUID']
        require(re.fullmatch('[0-9a-fA-F-]+', uuid), f'{target}: invalid profile identifier')
        destination = profiles / (uuid + '.mobileprovision')
        with destination.open('xb') as output:
            output.write(source.read_bytes())


def archive(work):
    work.mkdir(mode=0o700)
    for name in ('IOS_DEVELOPMENT_P12_BASE64', 'IOS_DEVELOPMENT_P12_PASSWORD',
                 'IOS_APP_PROFILE_BASE64', 'IOS_NSE_PROFILE_BASE64'):
        setting(name)
    team = setting('DEVELOPMENT_TEAM')
    build = setting('BUILD_NUMBER')
    install(work)
    # Release still sends production tokens. This variable expands only the
    # archive entitlement; distribution signing must replace it at export.
    args = ['-project', 'apple/Rho.xcodeproj', '-configuration', 'Release', f'DEVELOPMENT_TEAM={team}',
            f'CURRENT_PROJECT_VERSION={build}', 'APS_ENVIRONMENT=development']
    raw = run('cannot read Release settings', 'xcodebuild', *args, '-target', 'Rho', '-target', 'RhoNotifications',
              '-sdk', 'iphoneos', '-showBuildSettings', '-json')
    validate_settings(json.loads(raw), team)
    path = work / 'Rho.xcarchive'
    run('offline development archive failed', 'xcodebuild', 'archive', *args, '-scheme', 'Rho',
        '-destination', 'generic/platform=iOS', '-archivePath', path, '-derivedDataPath', work / 'DerivedData')
    verify(path / 'Products/Applications/rho.app', team, development=True)
    outputs = run('archive validation failed', 'scripts/check-archive.sh', path, build)
    with open(setting('GITHUB_OUTPUT'), 'ab') as output:
        output.write(outputs)


def distribute(work):
    team = setting('DEVELOPMENT_TEAM')
    destination = setting('DESTINATION')
    require(destination in ('upload', 'export'), 'unknown distribution destination')
    options = plistlib.loads(Path('apple/ExportOptions.plist').read_bytes())
    require(options['signingStyle'] == 'automatic', 'automatic distribution signing required')
    options.update(teamID=team, destination=destination)
    path = work / 'ExportOptions.plist'
    path.write_bytes(plistlib.dumps(options))
    export = work / 'export'
    run('cloud distribution failed', 'xcodebuild', '-exportArchive', '-archivePath', work / 'Rho.xcarchive',
        '-exportOptionsPlist', path, '-exportPath', export, '-allowProvisioningUpdates',
        '-authenticationKeyPath', setting('ASC_KEY_PATH'), '-authenticationKeyID', setting('ASC_KEY_ID'),
        '-authenticationKeyIssuerID', setting('ASC_ISSUER_ID'))
    if destination == 'export':
        packages = list(export.glob('*.ipa'))
        require(len(packages) == 1, 'expected one exported IPA')
        run('could not extract IPA', 'ditto', '-x', '-k', packages[0], work / 'unpacked')
        verify(work / 'unpacked/Payload/rho.app', team, development=False)


def cleanup(work):
    with ExitStack() as stack:
        stack.callback((work.parent / 'AuthKey.p8').unlink, missing_ok=True)
        if not work.exists():
            return
        stack.callback(shutil.rmtree, work)
        previous = work / 'search-list'
        if previous.exists():
            stack.callback(run, 'cannot restore keychain list', 'security', 'list-keychains', '-d', 'user', '-s',
                           *shlex.split(previous.read_text()))
        keychain = work / 'signing.keychain-db'
        if keychain.exists():
            stack.callback(run, 'cannot delete temporary keychain', 'security', 'delete-keychain', keychain)
        if (work / 'owns-profiles').exists():
            for profile in profile_directory().glob('*.mobileprovision'):
                stack.callback(profile.unlink, missing_ok=True)


if __name__ == '__main__':
    os.umask(0o077)
    try:
        if sys.argv[1] == 'gate':
            destination = mode(os.environ)
            if destination == 'skip' and os.environ['GITHUB_EVENT_NAME'] == 'push':
                print('::notice::TestFlight disabled. See README for signing setup.')
            with open(setting('GITHUB_OUTPUT'), 'a') as output:
                print(f'mode={destination}', file=output)
            sys.exit(0)
        command = {'archive': archive, 'distribute': distribute, 'cleanup': cleanup}[sys.argv[1]]
        command(Path(setting('RUNNER_TEMP')) / 'rho-signing')
    except Failure as failure:
        sys.exit(f'::error::{failure}')
    except Exception:
        sys.exit('::error::Signing step failed; check inputs and runner configuration')
