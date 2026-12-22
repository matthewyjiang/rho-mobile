"""One-time TestFlight signing setup for the owner's Mac. See docs/testflight.md.

Creates only what is missing in the Apple team, proves the result with an
offline Xcode build, then stores eight ios-signing environment secrets. Never
deletes, revokes, enables signing, or uploads. Rerun it after any failure.
Output is fixed text plus API Key IDs to choose from, the first expiry date and,
if cleanup fails, a temporary folder's path. When Apple refuses a request, it adds
the HTTP status, Apple's error code and which part of our request it names.
"""

import base64
import datetime
import fcntl
import getpass
import hashlib
import http.client
import json
import os
import plistlib
import re
import resource
import secrets
import shlex
import shutil
import signal
import ssl
import subprocess
import sys
import tempfile
import time
import warnings
from pathlib import Path
from urllib.parse import urlencode

CHECKOUT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(CHECKOUT / 'scripts'))
import signing  # noqa: E402
from signing import Failure, require  # noqa: E402

OWNER = 'matthewyjiang'
REPO = OWNER + '/rho-mobile'
ENVIRONMENT = 'ios-signing'
APP = signing.TARGETS['Rho']
NSE = signing.TARGETS['RhoNotifications']
SECRETS = ('IOS_ASC_KEY_P8', 'IOS_ASC_KEY_ID', 'IOS_ASC_ISSUER_ID', 'IOS_DEVELOPMENT_TEAM',
           'IOS_DEVELOPMENT_P12_BASE64', 'IOS_DEVELOPMENT_P12_PASSWORD',
           'IOS_APP_PROFILE_BASE64', 'IOS_NSE_PROFILE_BASE64')
API = 'api.appstoreconnect.apple.com'
OPENSSL = '/usr/bin/openssl'
SECURITY = '/usr/bin/security'
XCODEBUILD = '/usr/bin/xcodebuild'
CODESIGN = '/usr/bin/codesign'
# Certificates last a year; a rerun in the last month renews rather than reuses.
RENEW_WITHIN = datetime.timedelta(days=30)
KEYCHAIN_ITEM = ('-a', 'rho-mobile', '-s', APP + '.signing-setup')
ADMIN = ('Use a team API key with the Admin role (App Store Connect > Users and Access > Integrations) '
         'and check for an unsigned agreement, then rerun.')


def child_env(home=None):
    """Only what the tools need: no GH_DEBUG, tokens, proxies or OpenSSL overrides."""
    kept = ('HOME', 'USER', 'LOGNAME', 'TMPDIR', 'GH_CONFIG_DIR', 'XDG_CONFIG_HOME', 'DEVELOPER_DIR')
    env = {name: os.environ[name] for name in kept if name in os.environ}
    env.update(PATH='/usr/bin:/bin:/usr/sbin:/sbin', LC_ALL='C', GH_HOST='github.com',
               GH_PROMPT_DISABLED='1', GH_NO_UPDATE_NOTIFIER='1')
    if home:
        # Xcode leaves lock files in TMPDIR, so that goes with the throwaway home too.
        env.update(HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(home))
    return env


def attempt(*args, data=b'', home=None, fds=()):
    return subprocess.run([str(arg) for arg in args], input=data, capture_output=True, cwd='/',
                          env=child_env(home), pass_fds=fds)


def tool(reason, *args, **options):
    result = attempt(*args, **options)
    require(result.returncode == 0, reason)
    return result.stdout


# Local state: an encrypted signing key, its password in the login keychain, and
# a file of facts a rerun needs. `pending` names an Apple request with an unknown
# outcome, `known` lists the certificates from before an unfinished Xcode run,
# `certificate` and `github` say whether those writes ever started.

class State:
    def __init__(self, root):
        root.mkdir(mode=0o700, parents=True, exist_ok=True)
        require(not root.is_symlink() and root.stat().st_uid == os.getuid(), 'The setup folder is not yours.')
        root.chmod(0o700)
        self.key = root / 'signing-key.pem'
        self.log = root / 'xcode.log'
        self.path = root / 'state.json'
        self.lock = open(root / 'lock', 'w')
        try:
            fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            raise Failure('Setup is already running in another window.') from None
        self.values = json.loads(self.path.read_text()) if self.path.exists() else {}

    def set(self, **values):
        self.values.update(values)
        replace(self.path, json.dumps(self.values).encode())


def replace(path, data):
    fd, temporary = tempfile.mkstemp(dir=path.parent)
    with os.fdopen(fd, 'wb') as output:
        output.write(data)
        output.flush()
        os.fsync(output.fileno())
    os.replace(temporary, path)


def signing_key(state):
    """Returns the key's password, creating both on the first run."""
    found = attempt(SECURITY, 'find-generic-password', *KEYCHAIN_ITEM, '-w')
    require(found.returncode in (0, 44), 'Cannot read the login keychain. Unlock it, then rerun.')
    password = found.stdout.strip()
    if state.key.exists():
        require(password, 'The saved signing key has lost its keychain password. Stop and ask for help; '
                          'a new key would leave an unusable certificate behind.')
    else:
        require(not password and not state.values.get('certificate'),
                'The saved signing key is missing. Restore it from backup: a new key would leave an unusable '
                f'certificate behind. If setup never made a certificate, delete the {KEYCHAIN_ITEM[-1]} item in '
                'Keychain Access and rerun.')
        password = secrets.token_hex(32).encode()
        # `security -i` takes the command on stdin, so the password is in no argument list.
        command = ' '.join(('add-generic-password', *KEYCHAIN_ITEM, '-w')).encode() + b' ' + password + b'\n'
        tool('Cannot save to the login keychain.', SECURITY, '-i', data=command)
        saved = tool('Cannot read the login keychain.', SECURITY, 'find-generic-password', *KEYCHAIN_ITEM, '-w')
        require(saved.strip() == password, 'The login keychain did not save the password.')
        replace(state.key, tool('Cannot create a signing key.', OPENSSL, 'genrsa', '-aes256', '-passout', 'stdin',
                                '2048', data=password + b'\n'))
    return password


# App Store Connect

class Refused(Failure):
    """Apple answered no, so the request changed nothing."""


class Apple:
    """One team key. Of Apple's error text, only what `refusal` allows is shown."""

    def __init__(self, path, issuer):
        self.path, self.issuer = path, issuer
        self.key_id = path.stem[len('AuthKey_'):]
        self.key = path.read_bytes()

    def token(self):
        encode = lambda data: base64.urlsafe_b64encode(data).rstrip(b'=')
        now = int(time.time())
        head = {'alg': 'ES256', 'kid': self.key_id, 'typ': 'JWT'}
        # Apple accepts at most 20 minutes; each request signs its own token.
        claims = {'iss': self.issuer, 'iat': now, 'exp': now + 300, 'aud': 'appstoreconnect-v1'}
        message = b'.'.join(encode(json.dumps(part).encode()) for part in (head, claims))
        # The key goes through a pipe: neither its text nor its path is an argument.
        reader, writer = os.pipe()
        try:
            with os.fdopen(writer, 'wb') as pipe:
                pipe.write(self.key)
            der = tool('This API key cannot sign. Download it again.', OPENSSL, 'dgst', '-sha256', '-sign',
                       f'/dev/fd/{reader}', data=message, fds=(reader,))
        finally:
            os.close(reader)
        size = der[3]
        numbers = der[4:4 + size], der[6 + size:]
        return message + b'.' + encode(b''.join(int.from_bytes(n, 'big').to_bytes(32, 'big') for n in numbers))

    def send(self, step, method, path, unknown, query=None, body=None):
        """Returns the response's data. Raises Refused only when nothing changed. Follows no redirect or proxy."""
        headers = {'Authorization': 'Bearer ' + self.token().decode(), 'Content-Type': 'application/json'}
        connection = http.client.HTTPSConnection(API, timeout=60, context=ssl.create_default_context())
        status = None
        try:
            connection.request(method, path + ('?' + urlencode(query) if query else ''),
                               json.dumps(body) if body else None, headers)
            response = connection.getresponse()
            status, answer = response.status, response.read()
            if 400 <= status < 500 and status != 408:
                raise Refused(f'{step}: {refusal(status, answer, query, body)}')
            document = json.loads(answer)
            rows = document['data'] if method == 'GET' else [document['data']]
            if status in (200, 201) and all(row['id'] and row['attributes'] for row in rows):
                require(not document.get('links', {}).get('next'), f'{step}: more results than setup reads.')
                return document['data']
        except (OSError, http.client.HTTPException, ValueError, LookupError, TypeError, AttributeError, RecursionError):
            pass
        finally:
            connection.close()
        raise Failure(f"{step}: no clear answer from Apple{f' (HTTP {status})' if status else ''}. {unknown}")

    def list(self, step, path, **query):
        return self.send(step, 'GET', path, 'Check the network, then rerun.', query)

    def create(self, state, name, path, body):
        """Sends one POST. An unknown outcome stays recorded, so a rerun looks before it asks again."""
        state.set(pending=name)
        try:
            row = self.send('Create ' + name, 'POST', path, 'Rerun to check whether it was created.',
                            body={'data': body})
        except Refused:
            state.set(pending=None)
            raise
        state.set(pending=None)
        return row

    def app_access(self):
        try:
            apps = self.list('', '/v1/apps', **APP_QUERY)
        except Failure:
            return 'no access; damaged, revoked, or offline'
        return 'can read the app' if has_app(apps) else 'cannot see the app'


APP_QUERY = {'filter[bundleId]': APP, 'fields[apps]': 'bundleId', 'limit': 200}


def has_app(rows):
    return any(row['attributes']['bundleId'] == APP for row in rows)


def refusal(status, answer, query, body):
    """Describes a 4xx. Never repeats Apple's title, detail or IDs, or a location that is not in our own request."""
    reason = {401: 'Apple rejected this key and Issuer ID. Use a team key, not an individual one.',
              403: 'Apple denied permission. ' + ADMIN,
              409: 'Apple reports a conflict or a limit. Nothing was deleted. Review the team in the developer '
                   'portal, then rerun.',
              429: 'Apple is limiting requests. Wait an hour, then rerun.'}.get(status, 'Apple refused the request.')
    try:
        error = json.loads(answer)['errors'][0]
        code, source = error['code'], error.get('source') or {}
        # The families Apple uses; anything else could be a value rather than a code.
        known = re.fullmatch(r'(PARAMETER_ERROR|ENTITY_ERROR|STATE_ERROR|FORBIDDEN(_ERROR)?|NOT_AUTHORIZED|NOT_FOUND|'
                             r'RATE_LIMIT_EXCEEDED|ENTITY_UNPROCESSABLE)(\.[A-Z_]{1,40}){0,4}', code)
        place = [name for name in (source.get('parameter'), source.get('pointer'))
                 if name in [*(query or {}), *pointers(body)]]
        details = [code if known else 'unrecognized code'] + ['at ' + name for name in place]
    except (ValueError, LookupError, TypeError, AttributeError, RecursionError):
        details = ['no error code']
    return f"{reason} (HTTP {status}, {' '.join(details)})"


def pointers(body, prefix=''):
    """Every JSON pointer into our own request body."""
    for key, value in (body or {}).items():
        yield f'{prefix}/{key}'
        if isinstance(value, dict):
            yield from pointers(value, f'{prefix}/{key}')


def is_key(path):
    # An App Store Connect key is 257 bytes; 4096 only rejects an unrelated file.
    return (re.fullmatch(r'AuthKey_[A-Za-z0-9]+\.p8', path.name) and path.is_file() and not path.is_symlink()
            and path.stat().st_size <= 4096 and path.read_bytes().startswith(b'-----BEGIN PRIVATE KEY-----'))


def choose_key():
    issuer = private('Issuer ID (Users and Access > Integrations > Team Keys, hidden): ').lower()
    require(re.fullmatch('[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}', issuer), 'That is not an Issuer ID.')
    keys = [Apple(path, issuer) for path in sorted((Path.home() / 'Downloads').glob('AuthKey_*.p8')) if is_key(path)]
    print('\nKey IDs in Downloads:')
    for number, key in enumerate(keys, 1):
        print(f'  {number}. {key.key_id}: {key.app_access()}')
    print("  p. Another file\nReading the app does not prove a key's role. "
          'Pick the ID listed as Admin in Users and Access.')
    answer = ask('Key: ')
    if answer == 'p':
        path = Path(''.join(shlex.split(ask('Path to AuthKey_<Key ID>.p8: '))[:1])).expanduser().absolute()
        require(is_key(path), 'Expected an unrenamed AuthKey_<Key ID>.p8 file.')
        return Apple(path, issuer)
    require(answer in map(str, range(1, len(keys) + 1)), 'No key chosen.')
    return keys[int(answer) - 1]


class Team:
    """What exists now. Reads only."""

    def __init__(self, apple, public_key):
        require(has_app(apple.list('Read the app record', '/v1/apps', **APP_QUERY)),
                'This key cannot see the rho app record in App Store Connect.')
        devices = apple.list('Read devices', '/v1/devices', **{
            'filter[status]': 'ENABLED', 'filter[platform]': 'IOS', 'fields[devices]': 'udid,deviceClass,status',
            'limit': 200})
        self.phones = {row['attributes']['udid'] for row in devices if row['attributes']['deviceClass'] == 'IPHONE'
                       and row['attributes']['status'] == 'ENABLED'}
        require(self.phones, 'No enabled iPhone is registered. Copy its UDID from Xcode > Window > Devices and '
                             'Simulators, add it at developer.apple.com/account/resources/devices, then rerun.')
        rows = apple.list('Read App IDs', '/v1/bundleIds', **{'filter[identifier]': f'{APP},{NSE}', 'limit': 200})
        # Apple's filter can match more than the exact identifier.
        self.ids = {row['attributes']['identifier']: row for row in rows
                    if row['attributes']['identifier'] in (APP, NSE)}
        # Apple's spec lists `limit` for capabilities too, but its live API refuses any with a 400.
        self.push = APP in self.ids and any(
            row['attributes']['capabilityType'] == 'PUSH_NOTIFICATIONS'
            for row in apple.list('Read capabilities', f"/v1/bundleIds/{self.ids[APP]['id']}/bundleIdCapabilities"))
        self.certificates = development_certificates(apple)
        details = [certificate_details(content) for content in self.certificates.values()]
        renewal = datetime.datetime.now(datetime.timezone.utc) + RENEW_WITHIN
        ours = [row for row in details if row['public'] == public_key and row['expires'] > renewal]
        self.certificate = max(ours, key=lambda row: row['expires'])['der'] if ours else None
        teams = {row['team'] for row in details}
        prefixes = {row['attributes']['seedId'] for row in self.ids.values() if row['attributes'].get('seedId')}
        require(len(teams | prefixes) <= 1, 'The App IDs and certificates do not share one team prefix. '
                                            'The release workflow requires that.')

    def missing(self):
        return ([f'register App ID {name}' for name in (APP, NSE) if name not in self.ids]
                + ([] if self.push else ['enable push on the app (this invalidates its older profiles until renewed)'])
                + ([] if self.certificate else [f'create an Apple Development certificate ({len(self.certificates)} '
                                                'exist; none current from this setup)'])
                + ['let Xcode create or renew its two managed development profiles'])


def development_certificates(apple):
    rows = apple.list('Read certificates', '/v1/certificates',
                      **{'filter[certificateType]': 'DEVELOPMENT', 'limit': 200})
    return {row['id']: base64.b64decode(row['attributes']['certificateContent']) for row in rows}


def certificate_details(der):
    text = tool('Apple returned an unreadable certificate.', OPENSSL, 'x509', '-inform', 'DER', '-noout', '-pubkey',
                '-subject', '-enddate', '-nameopt', 'RFC2253', data=der).decode()
    key = re.search('-----BEGIN PUBLIC KEY-----(.*?)-----END PUBLIC KEY-----', text, re.S)
    team = re.findall(r'(?:=|,)\s*OU=([A-Z0-9]{10})(?=,|$)', text, re.M)
    end = re.search('notAfter=(.*)', text)
    require(key and len(team) == 1 and end, 'Apple returned a certificate without one team.')
    expires = datetime.datetime.strptime(end[1].strip(), '%b %d %H:%M:%S %Y %Z')
    return {'der': der, 'public': key[1].split(), 'team': team[0],
            'expires': expires.replace(tzinfo=datetime.timezone.utc)}


def complete(apple, state, team, password):
    """Creates what the plan listed. Returns the certificate."""
    pending = state.values.get('pending')

    def create(name, path, body):
        if pending == name:
            print(f'An earlier run asked Apple for this and got no clear answer: {name}.\n'
                  'It is not visible now. Check the developer portal before asking again.')
            require(ask('Type RETRY if it is not there: ') == 'RETRY', 'Stopped before a repeat request.')
        return apple.create(state, name, path, body)

    for identifier, label in ((APP, 'rho'), (NSE, 'rho notifications')):
        if identifier not in team.ids:
            team.ids[identifier] = create('App ID ' + identifier, '/v1/bundleIds', {
                'type': 'bundleIds', 'attributes': {'identifier': identifier, 'name': label, 'platform': 'IOS'}})
    if not team.push:
        create('push capability', '/v1/bundleIdCapabilities', {
            'type': 'bundleIdCapabilities', 'attributes': {'capabilityType': 'PUSH_NOTIFICATIONS'},
            'relationships': {'bundleId': {'data': {'type': 'bundleIds', 'id': team.ids[APP]['id']}}}})
    if not team.certificate:
        request = tool('Cannot create a certificate request.', OPENSSL, 'req', '-new', '-sha256', '-key', state.key,
                       '-passin', 'stdin', '-subj', '/CN=rho-mobile CI', data=password + b'\n').decode()
        # From here a lost key would strand a certificate, so signing_key refuses to replace it.
        state.set(certificate=True)
        row = create('development certificate', '/v1/certificates', {
            'type': 'certificates', 'attributes': {'certificateType': 'DEVELOPMENT', 'csrContent': request}})
        team.certificate = base64.b64decode(row['attributes']['certificateContent'])
        team.certificates[row['id']] = team.certificate
    state.set(pending=None)
    return team.certificate


# Xcode. A one-file app stands in for each bundle, in a throwaway home with a
# keychain holding only this identity, as on the release runner.

def stub_project(root):
    objects = {
        'P': {'isa': 'PBXProject', 'buildConfigurationList': 'PL', 'compatibilityVersion': 'Xcode 14.0',
              'mainGroup': 'G', 'targets': ['T'], 'projectDirPath': '', 'projectRoot': ''},
        'G': {'isa': 'PBXGroup', 'children': ['F', 'A'], 'sourceTree': '<group>'},
        'F': {'isa': 'PBXFileReference', 'lastKnownFileType': 'sourcecode.c.c', 'path': 'main.c',
              'sourceTree': '<group>'},
        'A': {'isa': 'PBXFileReference', 'explicitFileType': 'wrapper.application', 'path': 'Stub.app',
              'sourceTree': 'BUILT_PRODUCTS_DIR'},
        'B': {'isa': 'PBXBuildFile', 'fileRef': 'F'},
        'S': {'isa': 'PBXSourcesBuildPhase', 'buildActionMask': '2147483647', 'files': ['B'],
              'runOnlyForDeploymentPostprocessing': '0'},
        'T': {'isa': 'PBXNativeTarget', 'name': 'Stub', 'productName': 'Stub', 'productReference': 'A',
              'productType': 'com.apple.product-type.application', 'buildConfigurationList': 'TL',
              'buildPhases': ['S'], 'buildRules': [], 'dependencies': []},
        'PL': {'isa': 'XCConfigurationList', 'buildConfigurations': ['PC'], 'defaultConfigurationName': 'Release'},
        'TL': {'isa': 'XCConfigurationList', 'buildConfigurations': ['TC'], 'defaultConfigurationName': 'Release'},
        'PC': {'isa': 'XCBuildConfiguration', 'name': 'Release', 'buildSettings': {}},
        'TC': {'isa': 'XCBuildConfiguration', 'name': 'Release', 'buildSettings': {
            'SDKROOT': 'iphoneos', 'IPHONEOS_DEPLOYMENT_TARGET': '26.0', 'PRODUCT_NAME': 'Stub',
            'INFOPLIST_FILE': 'Info.plist', 'TARGETED_DEVICE_FAMILY': '1', 'CODE_SIGN_STYLE': 'Automatic',
            'CODE_SIGN_IDENTITY': 'Apple Development'}},
    }
    numbers = {name: f'{index:024X}' for index, name in enumerate(objects, 1)}

    def link(value):
        if isinstance(value, dict):
            return {key: link(item) for key, item in value.items()}
        if isinstance(value, list):
            return [link(item) for item in value]
        return numbers.get(value, value)

    project = root / 'Stub.xcodeproj'
    project.mkdir(parents=True)
    (project / 'project.pbxproj').write_bytes(plistlib.dumps({
        'archiveVersion': '1', 'classes': {}, 'objectVersion': '56', 'rootObject': numbers['P'],
        'objects': {numbers[name]: link(value) for name, value in objects.items()}}))
    (root / 'main.c').write_text('int main(void) { return 0; }\n')
    (root / 'Info.plist').write_bytes(plistlib.dumps({
        'CFBundleIdentifier': '$(PRODUCT_BUNDLE_IDENTIFIER)', 'CFBundleExecutable': '$(EXECUTABLE_NAME)',
        'CFBundleName': 'Stub', 'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1',
        'CFBundleShortVersionString': '1.0', 'RhoKeychainAccessGroup': f'$(DEVELOPMENT_TEAM).{APP}.shared'}))
    return project


def build(project, output, home, *settings):
    return attempt(XCODEBUILD, 'build', '-project', project, '-target', 'Stub', '-configuration', 'Release',
                   '-sdk', 'iphoneos', '-jobs', '8', f'SYMROOT={output}', f'OBJROOT={output}/obj', *settings, home=home)


def signed_build(project, output, home, target, team_id, *options):
    """Signs a stub with the app's own entitlements and the settings signing.py archives with."""
    return build(project, output, home, f'DEVELOPMENT_TEAM={team_id}', 'APS_ENVIRONMENT=development',
                 f'PRODUCT_BUNDLE_IDENTIFIER={signing.TARGETS[target]}',
                 f'CODE_SIGN_ENTITLEMENTS={CHECKOUT}/apple/{target}/{target}.entitlements', *options)


def check_xcode(work):
    version = attempt(XCODEBUILD, '-version')
    major = re.match(rb'Xcode (\d+)', version.stdout)
    require(version.returncode == 0 and major and int(major[1]) >= 26,
            'Xcode 26 or later is required. Open it once, then run: sudo xcode-select -s /Applications/Xcode.app')
    home = work / 'unsigned-home'
    home.mkdir()
    result = build(stub_project(work / 'stub'), work / 'unsigned', home, 'CODE_SIGNING_ALLOWED=NO')
    require(result.returncode == 0, 'Xcode cannot build for iPhone. Open Xcode, accept its license and install '
                                    'the iOS platform in Settings > Components, then rerun.')


def signing_home(home, p12, p12_password, fingerprint, intermediates):
    """A home whose only keychain holds only this identity. Also proves macOS can import the P12."""
    (home / 'Library/Preferences').mkdir(parents=True)
    (home / 'Library/Keychains').mkdir()
    keychain = home / 'signing.keychain-db'
    source = home / 'identity.p12'
    source.write_bytes(p12)
    password = secrets.token_hex(32)
    commands = [f'create-keychain -p {password} "{keychain}"', f'list-keychains -d user -s "{keychain}"',
                f'unlock-keychain -p {password} "{keychain}"', f'set-keychain-settings "{keychain}"',
                f'import "{source}" -k "{keychain}" -P {p12_password} -T {CODESIGN}',
                f'set-key-partition-list -S apple-tool:,apple:,codesign: -s -k {password} "{keychain}"']
    for number, certificate in enumerate(intermediates):
        path = home / f'intermediate-{number}.pem'
        path.write_bytes(certificate)
        commands.append(f'import "{path}" -k "{keychain}"')
    attempt(SECURITY, '-i', data='\n'.join(commands).encode() + b'\n', home=home)
    source.unlink()
    # The commands' effect is what matters: exactly this identity, trusted.
    found = tool('Cannot check the signing identity.', SECURITY, 'find-identity', '-v', '-p', 'codesigning', home=home)
    names = re.findall(rb'\d+\) ([\dA-F]{40}) "([^"]*)"', found)
    require(len(names) == 1 and names[0][0].decode() == fingerprint and names[0][1].startswith(b'Apple Development:'),
            'macOS does not trust the new certificate. Install the current Worldwide Developer Relations '
            'intermediate from apple.com/certificateauthority, then rerun.')
    return home


def provision(apple, state, team, project, home, work, team_id):
    """Has Xcode create or renew its managed profiles. Returns them by target."""
    state.set(known=sorted(team.certificates))
    profiles = {}
    for target in signing.TARGETS:
        output = work / ('managed-' + target)
        # xcodebuild accepts the key's path and IDs only as arguments. Without
        # -allowProvisioningDeviceRegistration it registers no device.
        result = signed_build(project, output, home, target, team_id, '-allowProvisioningUpdates',
                              '-authenticationKeyPath', apple.path, '-authenticationKeyID', apple.key_id,
                              '-authenticationKeyIssuerID', apple.issuer)
        # Kept only on failure. It can still name the team and devices, so it is the owner's to read.
        log = result.stdout + result.stderr
        for value in (str(apple.path), apple.key_id, apple.issuer):
            log = log.replace(value.encode(), b'[hidden]')
        replace(state.log, log)
        # Xcode should reuse this identity. `known` stays set, so a rerun asks before it can make another.
        require(set(development_certificates(apple)) <= set(team.certificates),
                'A new development certificate appeared while Xcode was running. Review it in the developer portal; '
                'nothing was revoked.')
        if result.returncode:
            state.set(known=None)
            raise Failure(f'{target}: Xcode could not create a development profile. {ADMIN} Xcode\'s own reason is in '
                       '~/Library/Application Support/rho-mobile-signing/xcode.log. It is private; do not share it.')
        profiles[target] = (output / 'Release-iphoneos/Stub.app/embedded.mobileprovision').read_bytes()
    state.log.unlink()
    state.set(known=None)
    return profiles


def check_profile(target, team_id, content, certificate, phones):
    bundle = signing.TARGETS[target]
    decoded = plistlib.loads(tool('Cannot read a profile.', SECURITY, 'cms', '-D', data=content))
    groups = [f'{team_id}.{bundle}', f'{team_id}.{APP}.shared']
    expected = {'application-identifier': groups[0], 'com.apple.developer.team-identifier': team_id,
                'get-task-allow': True, 'keychain-access-groups': groups, 'aps-environment': 'development'}
    signing.validate_claims(target, team_id, {'CFBundleIdentifier': bundle, 'RhoKeychainAccessGroup': groups[1]},
                            expected, decoded, development=True)
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    require(decoded['ExpirationDate'] > now, f'{target}: the profile has expired.')
    require(certificate in decoded['DeveloperCertificates'], f'{target}: the profile lacks this certificate.')
    require(phones & set(decoded.get('ProvisionedDevices', [])), f'{target}: the profile lacks a registered iPhone.')
    require(re.fullmatch('[0-9a-fA-F-]+', decoded['UUID']), f'{target}: invalid profile identifier.')
    return decoded


def prove_offline(project, home, work, team_id, profiles, decoded):
    """Signs both bundles the way the release workflow does: automatic, with no provisioning updates."""
    folder = home / 'Library/Developer/Xcode/UserData/Provisioning Profiles'
    folder.mkdir(parents=True)
    for target, content in profiles.items():
        (folder / (decoded[target]['UUID'] + '.mobileprovision')).write_bytes(content)
    for target in signing.TARGETS:
        output = work / ('offline-' + target)
        result = signed_build(project, output, home, target, team_id)
        require(result.returncode == 0, f'{target}: Xcode did not accept the profile offline. The release workflow '
                                        'would fail the same way.')
        app = output / 'Release-iphoneos/Stub.app'
        tool(f'{target}: invalid signature.', CODESIGN, '--verify', '--strict', app)
        signed = plistlib.loads(tool(f'{target}: unreadable signature.', CODESIGN, '-d', '--entitlements', '-',
                                     '--xml', app))
        require((app / 'embedded.mobileprovision').read_bytes() == profiles[target],
                f'{target}: Xcode chose another profile.')
        signing.validate_claims(target, team_id, plistlib.loads((app / 'Info.plist').read_bytes()), signed,
                                decoded[target], development=True)


# GitHub

class GitHub:
    def __init__(self):
        # The owner's PATH finds gh; children get a fixed one.
        self.gh = shutil.which('gh')
        require(self.gh, 'Install the GitHub CLI (cli.github.com) and run: gh auth login')

    def get(self, path):
        return json.loads(tool('GitHub did not answer. Check the network and run: gh auth status',
                               self.gh, 'api', '--hostname', 'github.com', path))

    def names(self, path, kind):
        document = self.get(f'{path}?per_page=100')
        rows = document[kind]
        require(document['total_count'] == len(rows), 'Too many GitHub settings to check.')
        return {row['name'] for row in rows}

    def check(self, state):
        repo = f'repos/{REPO}'
        environment = f'{repo}/environments/{ENVIRONMENT}'
        require(self.get('user')['login'] == OWNER, f'Sign in to GitHub as {OWNER}: gh auth switch')
        details = self.get(repo)
        require(details['full_name'] == REPO and not details['fork'] and details['permissions']['admin'],
                f'Admin access to {REPO} is required.')
        require(self.get(f'{repo}/branches/main')['protected'], 'The main branch is not protected.')
        policy = self.get(environment)['deployment_branch_policy']
        require(policy == {'protected_branches': False, 'custom_branch_policies': True},
                f'{ENVIRONMENT} must use a custom branch policy.')
        rules = self.get(f'{environment}/deployment-branch-policies')
        require([(rule['name'], rule.get('type')) for rule in rules['branch_policies']] == [('main', 'branch')],
                f'{ENVIRONMENT} must allow only the main branch.')
        variables = (self.names(f'{repo}/actions/variables', 'variables')
                     | self.names(f'{environment}/variables', 'variables'))
        require('IOS_SIGNING_ENABLED' not in variables, 'Signing is enabled. Setup runs only while it is off.')
        require(not self.names(f'{repo}/actions/secrets', 'secrets') & set(SECRETS),
                'A new secret name exists at repository level. It belongs only in the environment.')
        stored = self.names(f'{environment}/secrets', 'secrets')
        require(stored <= set(SECRETS), f'{ENVIRONMENT} has a secret this setup does not know.')
        require(not stored or state.values.get('github'), f'{ENVIRONMENT} already has secrets that this Mac '
                                                          'did not store.')
        return stored

    def store(self, state, values):
        for name, value in values.items():
            require(0 < len(value) <= 48 * 1024, f'{name} is {len(value)} bytes; GitHub accepts 1 to 49152.')
        state.set(github=True)
        for name in SECRETS:
            tool(f'GitHub did not confirm {name}. Keep signing off and rerun to store all eight again.',
                 self.gh, 'secret', 'set', name, '-R', REPO, '--env', ENVIRONMENT, data=values[name])
        require(self.check(state) == set(SECRETS), 'GitHub does not list all eight secrets. Rerun.')


def ask(prompt):
    return input(prompt).strip()


def private(prompt):
    with warnings.catch_warnings():
        # Without a terminal, getpass would echo the answer.
        warnings.simplefilter('error', getpass.GetPassWarning)
        return getpass.getpass(prompt).strip()


def setup(work):
    state = State(Path.home() / 'Library/Application Support/rho-mobile-signing')
    print('Checking GitHub and Xcode. Nothing changes yet.')
    github = GitHub()
    github.check(state)
    check_xcode(work)
    apple = choose_key()
    password = signing_key(state)
    public = tool('Cannot open the saved signing key.', OPENSSL, 'rsa', '-in', state.key, '-passin', 'stdin',
                  '-pubout', data=password + b'\n').decode().split('-----')[2].split()
    team = Team(apple, public)
    known = state.values.get('known')
    if known is not None and not set(team.certificates) <= set(known):
        print('\nA development certificate has appeared since an earlier run stopped in Xcode. Setup may have '
              'made it.\nReview it in the developer portal. Continuing may add another.')
        require(ask('Type EXPECTED if you recognize it: ') == 'EXPECTED', 'Stopped before running Xcode again.')

    print('\nThis will, in the Apple team:')
    for line in team.missing():
        print('  - ' + line)
    print(f'Then, after an offline signing check, store eight secrets in {ENVIRONMENT} on {REPO}.\n'
          'It will not delete, revoke, upload or turn signing on.')
    require(ask('Type SETUP to continue: ') == 'SETUP', 'Cancelled. Nothing changed at Apple or GitHub.')

    certificate = complete(apple, state, team, password)
    details = certificate_details(certificate)
    require(details['public'] == public, 'Apple returned a certificate for another key.')
    team_id = details['team']
    pem = ssl.DER_cert_to_PEM_cert(certificate).encode()
    (work / 'certificate.pem').write_bytes(pem)
    p12_password = secrets.token_hex(32)
    p12 = tool('Cannot package the identity.', OPENSSL, 'pkcs12', '-export', '-inkey', state.key, '-in',
               work / 'certificate.pem', '-passin', 'stdin', '-passout', 'stdin',
               data=password + b'\n' + p12_password.encode() + b'\n')
    # The throwaway homes cannot see intermediates in the login keychain.
    found = attempt(SECURITY, 'find-certificate', '-a', '-p', '-c',
                    'Apple Worldwide Developer Relations Certification Authority').stdout
    intermediates = set(re.findall(b'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----\n', found, re.S))
    fingerprint = hashlib.sha1(certificate).hexdigest().upper()
    homes = [signing_home(work / name, p12, p12_password, fingerprint, intermediates) for name in ('online', 'offline')]

    print('Xcode is creating the profiles.')
    project = work / 'stub/Stub.xcodeproj'
    profiles = provision(apple, state, team, project, homes[0], work, team_id)
    decoded = {target: check_profile(target, team_id, content, certificate, team.phones)
               for target, content in profiles.items()}
    print('Checking an offline signed build of both bundles.')
    prove_offline(project, homes[1], work, team_id, profiles, decoded)

    print('Storing the secrets.')
    github.check(state)
    github.store(state, {
        'IOS_ASC_KEY_P8': base64.b64encode(apple.key), 'IOS_ASC_KEY_ID': apple.key_id.encode(),
        'IOS_ASC_ISSUER_ID': apple.issuer.encode(), 'IOS_DEVELOPMENT_TEAM': team_id.encode(),
        'IOS_DEVELOPMENT_P12_BASE64': base64.b64encode(p12), 'IOS_DEVELOPMENT_P12_PASSWORD': p12_password.encode(),
        'IOS_APP_PROFILE_BASE64': base64.b64encode(profiles['Rho']),
        'IOS_NSE_PROFILE_BASE64': base64.b64encode(profiles['RhoNotifications'])})
    expires = min(details['expires'].date(), *(row['ExpirationDate'].date() for row in decoded.values()))
    print('\nDone: all eight secrets are stored and signing is still off.\n'
          f'They work until {expires}. To renew, rerun in the 30 days before that.\n'
          'Distribution signing is not proven until the export-only run on GitHub passes.')


def main():
    os.umask(0o077)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    # Closing the window must still remove the temporary keychains.
    for number in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(number, signal.default_int_handler)
    for name in ('SSL_CERT_FILE', 'SSL_CERT_DIR'):
        os.environ.pop(name, None)
    try:
        require(sys.platform == 'darwin' and os.getuid() != 0, 'Run this on the Mac, without sudo.')
        require(sys.flags.isolated and sys.stdin.isatty() and sys.stdout.isatty(),
                'Run the documented command in a Terminal window.')
        work = Path(tempfile.mkdtemp(prefix='rho-setup-')).resolve()
        try:
            setup(work)
        finally:
            # An Xcode helper may still be writing there; that must not hide the outcome.
            shutil.rmtree(work, ignore_errors=True)
            if work.exists():
                print(f'Delete this temporary folder: {work}')
    except Failure as reason:
        sys.exit(f'\nStopped: {reason}')
    except (KeyboardInterrupt, EOFError):
        sys.exit('\nStopped. Rerun to continue; finished steps are reused.')
    except Exception as error:
        # The type and line locate a bug without printing any value.
        frame = error.__traceback__
        while frame.tb_next:
            frame = frame.tb_next
        sys.exit(f'\nStopped unexpectedly ({type(error).__name__}, line {frame.tb_lineno}). Rerun, or '
                 'report this line.')


if __name__ == '__main__':
    main()
