"""Runs mac_bootstrap.py in a pseudo-terminal against a fake Apple, GitHub and Xcode. No accounts or credentials."""

import base64
import datetime
import json
import os
import plistlib
import pty
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

SCRIPTS = Path(__file__).resolve().parent
OPENSSL = shutil.which('openssl')
APP = 'com.matthewyjiang.rho'
NSE = APP + '.notifications'
TEAM = 'FAKETEAM01'
ISSUER = '00000000-0000-4000-8000-000000000000'
PHONE = '00008110-000000000000001E'
TIMEOUT = 60  # seconds a setup run may take; about 2 with the fakes
SECRETS = {'IOS_ASC_KEY_P8', 'IOS_ASC_KEY_ID', 'IOS_ASC_ISSUER_ID', 'IOS_DEVELOPMENT_TEAM', 'IOS_DEVELOPMENT_P12_BASE64',
           'IOS_DEVELOPMENT_P12_PASSWORD', 'IOS_APP_PROFILE_BASE64', 'IOS_NSE_PROFILE_BASE64'}

CONFIG = '''[req]
distinguished_name=dn
[dn]
[ca]
basicConstraints=critical,CA:TRUE
keyUsage=critical,keyCertSign
subjectKeyIdentifier=hash
[leaf]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
'''

# Runs the real entry point; only tool paths, the API connection and the platform name are replaced.
DRIVER = '''
import http.client, sys
sys.path.insert(0, {scripts!r})
import mac_bootstrap as b
sys.platform = 'darwin'
for name in ('SECURITY', 'XCODEBUILD', 'CODESIGN'):
    setattr(b, name, {tools!r} + '/' + name.lower())
assert b.API == 'api.appstoreconnect.apple.com'
b.http.client.HTTPSConnection = lambda host, timeout, context: http.client.HTTPConnection('127.0.0.1', {port}, timeout=5)
b.main()
'''

# Stands in for security, xcodebuild, codesign and gh, by the name it runs as.
TOOL = r'''#!%s -I
import json, os, plistlib, re, shlex, subprocess, sys, urllib.request
from pathlib import Path
world = Path(__file__).resolve().parent.parent
name, args, home = Path(sys.argv[0]).name, sys.argv[1:], Path(os.environ['HOME'])
data = sys.stdin.buffer.read()
with open(world / 'calls', 'a') as log:
    print(json.dumps([name, args, sorted(os.environ)]), file=log)
fail = (world / 'fail').read_text() if (world / 'fail').exists() else ''

def openssl(*a, data=b''):
    return subprocess.run(['openssl', *a], input=data, capture_output=True)

def fake(path):
    return urllib.request.urlopen('http://127.0.0.1:' + (world / 'port').read_text() + path).read()

def security(args, data=b''):
    passwords = world / 'keychain'
    if args[0] == '-i':
        for line in data.decode().splitlines():
            security(shlex.split(line))
    elif args[0] == 'add-generic-password':
        passwords.write_text(args[args.index('-w') + 1])
    elif args[0] == 'find-generic-password':
        if not passwords.exists():
            sys.exit(44)
        print(passwords.read_text())
    elif args[0] == 'import' and '-P' in args:
        out = openssl('pkcs12', '-in', args[1], '-nodes', '-passin', 'pass:' + args[args.index('-P') + 1])
        (home / 'identity').write_bytes(openssl('x509', data=out.stdout).stdout)
    elif args[0] == 'find-identity':
        print1 = openssl('x509', '-noout', '-fingerprint', '-sha1', data=(home / 'identity').read_bytes()).stdout.decode()
        if 'untrusted' not in fail:
            print('  1) ' + print1.split('=')[1].strip().replace(':', '') + ' "Apple Development: Fixture (X)"')
    elif args[0] == 'cms':
        sys.stdout.buffer.write(openssl('smime', '-verify', '-noverify', '-inform', 'DER', data=data).stdout)

def xcodebuild(args):
    if args == ['-version']:
        return print('Xcode 26.6')
    settings = dict(a.split('=', 1) for a in args if re.match('[A-Z_]+=', a))
    if settings.get('CODE_SIGNING_ALLOWED') == 'NO':
        return
    bundle, folder = settings['PRODUCT_BUNDLE_IDENTIFIER'], home / 'Library/Developer/Xcode/UserData/Provisioning Profiles'
    if '-allowProvisioningUpdates' in args:
        assert Path(args[args.index('-authenticationKeyPath') + 1]).is_file()
        if 'xcode' in fail:
            sys.exit(65)
        profile = fake('/fake/profile?bundle=' + bundle)
    else:
        found = [p.read_bytes() for p in folder.glob('*.mobileprovision')]
        decode = lambda p: plistlib.loads(openssl('smime', '-verify', '-noverify', '-inform', 'DER', data=p).stdout)
        found = [p for p in found if decode(p)['Entitlements']['application-identifier'].endswith('.' + bundle)]
        if 'offline' in fail or not found:
            sys.exit(65)
        profile = found[0]
    app = Path(settings['SYMROOT']) / 'Release-iphoneos/Stub.app'
    app.mkdir(parents=True)
    root, team = Path(args[args.index('-project') + 1]).parent, settings['DEVELOPMENT_TEAM']
    assert settings['APS_ENVIRONMENT'] == 'development'
    expand = lambda p: plistlib.loads(p.read_bytes().replace(b'$(APS_ENVIRONMENT)', b'development').replace(b'$(AppIdentifierPrefix)', team.encode() + b'.')
        .replace(b'$(DEVELOPMENT_TEAM)', team.encode()).replace(b'$(PRODUCT_BUNDLE_IDENTIFIER)', bundle.encode()))
    claims = {'application-identifier': team + '.' + bundle, 'com.apple.developer.team-identifier': team,
              'get-task-allow': True, **expand(Path(settings['CODE_SIGN_ENTITLEMENTS']))}
    (app / 'embedded.mobileprovision').write_bytes(profile)
    (app / 'Info.plist').write_bytes(plistlib.dumps(expand(root / 'Info.plist')))
    (app / 'claims').write_bytes(plistlib.dumps(claims))

def codesign(args):
    if '-d' in args:
        sys.stdout.buffer.write((Path(args[-1]) / 'claims').read_bytes())

def gh(args):
    github = json.loads((world / 'github').read_text())
    if args[0] == 'api':
        path = args[-1].split('?')[0]
        if path not in github['get']:
            sys.exit(1)
        return print(json.dumps(github['get'][path]))
    assert args[:2] == ['secret', 'set'] and args[3:] == ['-R', 'matthewyjiang/rho-mobile', '--env', 'ios-signing']
    if args[2] in fail:
        sys.exit(1)
    listed = github['get']['repos/matthewyjiang/rho-mobile/environments/ios-signing/secrets']
    if args[2] not in github['values']:
        listed['secrets'].append({'name': args[2]})
        listed['total_count'] += 1
    github['values'][args[2]] = data.decode()
    (world / 'github').write_text(json.dumps(github))

{'security': lambda a: security(a, data), 'xcodebuild': xcodebuild, 'codesign': codesign, 'gh': gh}[name](args)
''' % sys.executable


def openssl(*args, data=b'', path=OPENSSL):
    return subprocess.run([path, *map(str, args)], input=data, capture_output=True, check=True).stdout


class World:
    """A fake Apple team behind HTTP, plus the folder the fake tools read."""

    def __init__(self, root):
        self.root = root
        self.home = root / 'home'
        self.downloads = self.home / 'Downloads'
        self.downloads.mkdir(parents=True)
        (root / 'bin').mkdir()
        for name in ('security', 'xcodebuild', 'codesign', 'gh'):
            path = root / 'bin' / name
            path.write_text(TOOL)
            path.chmod(0o700)
        (root / 'c.cnf').write_text(CONFIG)
        openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', root / 'ca.key', '-out', root / 'ca.pem',
                '-days', '30', '-config', root / 'c.cnf', '-extensions', 'ca', '-subj', '/CN=Fixture CA')
        self.keys = {}
        self.add_key('ADMINKEY01')
        self.team = TEAM
        self.posts, self.deny, self.vanish, self.hide = [], {}, set(), set()
        self.stray, self.days = False, 365
        self.devices = [{'udid': PHONE, 'deviceClass': 'IPHONE', 'status': 'ENABLED'}]
        self.bundles, self.capabilities, self.certificates = [], [], []
        repo = 'repos/matthewyjiang/rho-mobile'
        environment = repo + '/environments/ios-signing'
        empty = lambda kind: {'total_count': 0, kind: []}
        self.github(get={
            'user': {'login': 'matthewyjiang'},
            repo: {'full_name': 'matthewyjiang/rho-mobile', 'fork': False, 'permissions': {'admin': True}},
            repo + '/branches/main': {'protected': True},
            environment: {'deployment_branch_policy': {'protected_branches': False, 'custom_branch_policies': True}},
            environment + '/deployment-branch-policies': {'branch_policies': [{'name': 'main', 'type': 'branch'}]},
            repo + '/actions/variables': empty('variables'), environment + '/variables': empty('variables'),
            repo + '/actions/secrets': {'total_count': 1, 'secrets': [{'name': 'ASC_KEY_P8'}]},
            environment + '/secrets': empty('secrets')}, values={})
        world = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                world.answer(self)

            do_POST = do_GET

        self.server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.port = self.server.server_address[1]
        (root / 'port').write_text(str(self.port))
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()

    def add_key(self, key_id):
        path = self.downloads / f'AuthKey_{key_id}.p8'
        key = openssl('genpkey', '-algorithm', 'EC', '-pkeyopt', 'ec_paramgen_curve:P-256')
        path.write_bytes(key)
        self.keys[key_id] = openssl('pkey', '-pubout', data=key)

    def github(self, **update):
        path = self.root / 'github'
        document = json.loads(path.read_text()) if path.exists() else {}
        document.update(update)
        path.write_text(json.dumps(document))
        return document

    def change(self, path, value):
        document = self.github()
        suffix = {'variables': '/actions/variables', 'secrets': '/actions/secrets'}.get(path)
        document['get']['repos/matthewyjiang/rho-mobile' + suffix if suffix else path] = value
        self.github(**document)

    def authorized(self, token):
        """Checks the JWT with the public key, as Apple does."""
        head, claims, signature = token.split('.')
        decode = lambda text: base64.urlsafe_b64decode(text + '=' * (-len(text) % 4))
        key_id, claims_ = json.loads(decode(head))['kid'], json.loads(decode(claims))
        raw = decode(signature)
        numbers = b''
        for part in (raw[:32], raw[32:]):
            value = int.from_bytes(part, 'big')
            value = value.to_bytes(value.bit_length() // 8 + 1, 'big')
            numbers += bytes((2, len(value))) + value
        with tempfile.TemporaryDirectory() as folder:
            public, der = Path(folder) / 'public', Path(folder) / 'signature'
            public.write_bytes(self.keys[key_id])
            der.write_bytes(bytes((0x30, len(numbers))) + numbers)
            openssl('dgst', '-sha256', '-verify', public, '-signature', der, data=f'{head}.{claims}'.encode())
        return (claims_['iss'] == ISSUER and claims_['aud'] == 'appstoreconnect-v1'
                and claims_['exp'] - claims_['iat'] <= 1200 and key_id not in self.deny)

    def answer(self, request):
        url = urlsplit(request.path)
        if url.path == '/fake/profile':
            return self.reply(request, 200, self.profile(parse_qs(url.query)['bundle'][0]))
        if not self.authorized(request.headers['Authorization'].split()[1]):
            return self.reply(request, 401, b'{"errors": [{"detail": "SENSITIVE"}]}')
        kind = url.path.split('/')[-1]
        sent = request.rfile.read(int(request.headers.get('Content-Length') or 0))
        if (request.command, kind) in self.deny:
            refusal = self.deny[request.command, kind]
            status, errors = refusal if isinstance(refusal, tuple) else (refusal, [{'detail': 'SENSITIVE'}])
            body = errors if isinstance(errors, bytes) else json.dumps({'errors': errors}).encode()
            return self.reply(request, status, body)
        if kind == 'bundleIdCapabilities' and request.command == 'GET' and url.query:
            # Apple's spec lists `limit` here, but its live API refuses it.
            name = url.query.split('=')[0]
            return self.reply(request, 400, json.dumps({'errors': [{
                'status': '400', 'code': 'PARAMETER_ERROR.ILLEGAL', 'title': 'SENSITIVE', 'source': {'parameter': name},
                'detail': f"The parameter '{name}' can not be used with this request"}]}).encode())
        if request.command == 'GET':
            rows = {'apps': [{'bundleId': APP}], 'devices': self.devices, 'bundleIds': self.bundles,
                    'bundleIdCapabilities': self.capabilities, 'certificates': self.certificates}[kind]
            rows = [] if kind in self.hide else rows
            data = [{'id': row.get('id', str(n)), 'attributes': row} for n, row in enumerate(rows)]
            return self.reply(request, 200, json.dumps({'data': data, 'links': {}}).encode())
        body = json.loads(sent)['data']
        self.posts.append(kind)
        row = dict(body['attributes'], id=str(uuid.uuid4()))
        if kind == 'bundleIds':
            row['seedId'] = self.team
            self.bundles.append(row)
        elif kind == 'bundleIdCapabilities':
            assert body['relationships']['bundleId']['data']['id'] == self.bundles[0]['id']
            self.capabilities.append(row)
        elif kind == 'certificates':
            request_ = openssl('req', '-pubkey', '-noout', data=row['csrContent'].encode())
            row = self.certificate(request_)
        if kind in self.vanish:
            request.connection.close()
            return
        self.reply(request, 201, json.dumps({'data': {'id': row['id'], 'attributes': row}}).encode())

    def reply(self, request, status, data):
        request.send_response(status)
        request.send_header('Content-Length', str(len(data)))
        request.end_headers()
        request.wfile.write(data)

    def certificate(self, public):
        path = self.root / 'public.pem'
        path.write_bytes(public)
        pem = openssl('x509', '-new', '-force_pubkey', path, '-CA', self.root / 'ca.pem', '-CAkey', self.root / 'ca.key',
                      '-days', self.days, '-extfile', self.root / 'c.cnf', '-extensions', 'leaf', '-subj',
                      f'/UID=X/CN=Apple Development: Fixture (X)/OU={self.team}/O=Fixture/C=US')
        content = base64.b64encode(openssl('x509', '-outform', 'DER', data=pem)).decode()
        row = {'id': str(uuid.uuid4()), 'certificateContent': content}
        self.certificates.append(row)
        return row

    def someone_elses_certificate(self):
        self.certificate(openssl('rsa', '-in', self.root / 'ca.key', '-pubout'))

    def profile(self, bundle):
        """What Xcode's managed profile holds; `edit_profile` spoils it."""
        claims = {'application-identifier': f'{TEAM}.{bundle}', 'com.apple.developer.team-identifier': TEAM,
                  'get-task-allow': True, 'keychain-access-groups': [TEAM + '.*']}
        if bundle == APP:
            claims['aps-environment'] = 'development'
        now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
        document = {'ApplicationIdentifierPrefix': [TEAM], 'TeamIdentifier': [TEAM], 'Entitlements': claims,
                    'IsXcodeManaged': True, 'Name': 'iOS Team Provisioning Profile: ' + bundle, 'Version': 1,
                    'DeveloperCertificates': [base64.b64decode(row['certificateContent']) for row in self.certificates],
                    'ProvisionedDevices': [row['udid'] for row in self.devices], 'UUID': str(uuid.uuid4()),
                    'CreationDate': now, 'ExpirationDate': now + datetime.timedelta(days=15)}
        self.edit_profile(document)
        if self.stray:
            self.someone_elses_certificate()
        return openssl('smime', '-sign', '-nodetach', '-binary', '-outform', 'DER', '-signer', self.root / 'ca.pem',
                       '-inkey', self.root / 'ca.key', data=plistlib.dumps(document))

    def edit_profile(self, document):
        pass


class Setup(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.world = World(Path(temp.name).resolve())
        self.addCleanup(self.world.close)
        self.transcripts = []

    def run_setup(self, answers=None):
        """Answers each prompt; returns (exit status, everything the terminal showed)."""
        answers = {'hidden): ': ISSUER, 'Key: ': '1', 'SETUP to continue: ': 'SETUP', **(answers or {})}
        driver = DRIVER.format(scripts=str(SCRIPTS), tools=str(self.world.root / 'bin'), port=self.world.port)
        temporary = self.world.root / 'tmp'
        temporary.mkdir(exist_ok=True)
        env = {'HOME': str(self.world.home), 'PATH': f"{self.world.root / 'bin'}:{os.environ['PATH']}",
               'TMPDIR': str(temporary), 'GH_DEBUG': 'api', 'GH_TOKEN': 'canary', 'HTTPS_PROXY': 'http://127.0.0.1:1'}
        pid, terminal = pty.fork()
        if not pid:
            os.execve(sys.executable, [sys.executable, '-I', '-B', '-c', driver], env)
        shown, answered, deadline = '', 0, time.monotonic() + TIMEOUT
        try:
            while time.monotonic() < deadline:
                if not select.select([terminal], [], [], 1)[0]:
                    continue
                try:
                    data = os.read(terminal, 65536)
                except OSError:
                    data = b''
                if not data:
                    break
                shown += data.decode()
                for prompt, answer in answers.items():
                    if shown[answered:].endswith(prompt):
                        answered = len(shown)
                        if answer is signal.SIGHUP:
                            os.kill(pid, answer)
                        else:
                            os.write(terminal, answer.encode() + b'\n')
            else:
                os.kill(pid, signal.SIGKILL)
                self.fail('timed out after: ' + shown)
        finally:
            os.close(terminal)
            status = os.waitpid(pid, 0)[1]
        self.transcripts.append(shown)
        self.assertEqual(list(temporary.iterdir()), [], 'temporary files were left behind')
        return os.waitstatus_to_exitcode(status), shown

    def stops(self, reason, answers=None, stored=()):
        status, shown = self.run_setup(answers)
        self.assertEqual(status, 1, shown)
        self.assertIn(reason, ' '.join(shown.split()))
        self.assertEqual(set(self.world.github()['values']), set(stored))
        return shown

    def succeeds(self, answers=None):
        status, shown = self.run_setup(answers)
        self.assertEqual(status, 0, shown)
        self.assertIn('all eight secrets are stored and signing is still off', shown)
        return self.world.github()['values']

    def calls(self):
        return [json.loads(line) for line in (self.world.root / 'calls').read_text().splitlines()]

    def fail_tool(self, what):
        (self.world.root / 'fail').write_text(what)

    def test_first_run_stores_usable_values_and_leaks_none(self):
        values = self.succeeds()
        self.assertEqual(set(values), SECRETS)
        self.assertEqual(self.world.posts, ['bundleIds', 'bundleIds', 'bundleIdCapabilities', 'certificates'])
        self.assertEqual([row['identifier'] for row in self.world.bundles], [APP, NSE])
        self.assertEqual((values['IOS_ASC_KEY_ID'], values['IOS_ASC_ISSUER_ID'], values['IOS_DEVELOPMENT_TEAM']),
                         ('ADMINKEY01', ISSUER, TEAM))
        key = (self.world.downloads / 'AuthKey_ADMINKEY01.p8').read_bytes()
        self.assertEqual(base64.b64decode(values['IOS_ASC_KEY_P8']), key)
        self.assertEqual(self.identity(values), base64.b64decode(self.world.certificates[0]['certificateContent']))

        folder = self.world.home / 'Library/Application Support/rho-mobile-signing'
        self.assertIn('ENCRYPTED', (folder / 'signing-key.pem').read_text())
        for path in [folder, *folder.iterdir()]:
            self.assertEqual(path.stat().st_mode & 0o077, 0)
        hidden = [values['IOS_DEVELOPMENT_P12_PASSWORD'], (self.world.root / 'keychain').read_text(),
                  key.decode().splitlines()[1], *(values[name][:40] for name in SECRETS if name.endswith('BASE64'))]
        arguments = json.dumps(self.calls())
        saved = ''.join(path.read_text() for path in folder.iterdir())
        for value in hidden:
            self.assertNotIn(value, arguments + self.transcripts[0] + saved)
        for value in (ISSUER, TEAM, PHONE):
            self.assertNotIn(value, self.transcripts[0] + saved)
        for _, _, env in self.calls():
            self.assertFalse({'GH_DEBUG', 'GH_TOKEN', 'HTTPS_PROXY'} & set(env))

    def test_rerun_reuses_everything_at_apple(self):
        first = self.succeeds()
        posts = list(self.world.posts)
        second = self.succeeds()
        self.assertEqual(self.world.posts, posts)
        self.assertNotEqual(first['IOS_DEVELOPMENT_P12_PASSWORD'], second['IOS_DEVELOPMENT_P12_PASSWORD'])

    def test_existing_resources_and_near_matches(self):
        self.world.bundles = [{'id': 'a', 'identifier': APP, 'seedId': TEAM},
                              {'id': 'b', 'identifier': NSE + '.other', 'seedId': 'OTHER'}]
        self.world.capabilities = [{'capabilityType': 'PUSH_NOTIFICATIONS'}]
        self.world.someone_elses_certificate()
        self.succeeds()
        self.assertEqual(self.world.posts, ['bundleIds', 'certificates'])

    def test_nothing_changes_before_confirmation(self):
        self.stops('Cancelled', {'SETUP to continue: ': 'yes'})
        self.stops('Rerun to continue', {'SETUP to continue: ': signal.SIGHUP})
        self.assertEqual(self.world.posts, [])
        self.assertFalse([call for call in self.calls() if '-allowProvisioningUpdates' in call[1]])

    def test_key_choice(self):
        self.world.add_key('OTHERKEY02')
        self.world.deny['ADMINKEY01'] = 401
        (self.world.downloads / 'AuthKey_NOTAKEY003.p8').write_text('text')
        (self.world.downloads / 'AuthKey_LINKKEY004.p8').symlink_to('AuthKey_OTHERKEY02.p8')
        (self.world.downloads / 'AuthKey_TRUNCATED5.p8').write_text('-----BEGIN PRIVATE KEY-----\n')
        shown = self.stops('No key chosen', {'Key: ': ''})
        self.assertIn('1. ADMINKEY01: no access', shown)
        self.assertIn('3. TRUNCATED5: no access', shown)
        self.assertIn('2. OTHERKEY02: can read the app', shown)
        self.assertNotIn('003', shown)
        self.assertNotIn('004', shown)
        self.stops('Read the app record: Apple rejected this key')
        moved = self.world.home / 'My Keys'
        moved.mkdir()
        (self.world.downloads / 'AuthKey_OTHERKEY02.p8').rename(moved / 'AuthKey_OTHERKEY02.p8')
        (self.world.downloads / 'AuthKey_LINKKEY004.p8').unlink()
        path = str(moved / 'AuthKey_OTHERKEY02.p8').replace(' ', '\\ ')
        self.assertEqual(self.succeeds({'Key: ': 'p', '.p8: ': path})['IOS_ASC_KEY_ID'], 'OTHERKEY02')

    def test_denied_permission_recommends_admin_without_echoing_apple(self):
        for kind, step in (('bundleIds', 'App ID ' + APP), ('certificates', 'development certificate')):
            with self.subTest(kind=kind):
                self.world.deny = {('POST', kind): 403}
                shown = self.stops(f'Create {step}: Apple denied permission. Use a team API key with the Admin role')
                self.assertNotIn('SENSITIVE', shown)
        self.world.deny = {}
        self.fail_tool('xcode')
        self.stops('Rho: Xcode could not create a development profile. Use a team API key with the Admin role')
        log = self.world.home / 'Library/Application Support/rho-mobile-signing/xcode.log'
        self.assertEqual(log.stat().st_mode & 0o077, 0)
        self.fail_tool('')
        self.world.someone_elses_certificate()
        self.succeeds()
        self.assertFalse(log.exists())
        self.assertEqual(self.world.posts.count('certificates'), 1)

    def test_refusal_names_step_status_and_code_then_reruns(self):
        self.world.bundles = [{'id': 'a', 'identifier': APP, 'seedId': TEAM}]
        cases = [('GET', 'devices', 400, 'PARAMETER_ERROR.ILLEGAL', {'parameter': 'limit'}, 'Read devices', ' at limit'),
                 ('POST', 'bundleIds', 422, 'ENTITY_ERROR.ATTRIBUTE.INVALID', {'pointer': '/data/attributes/name'},
                  'Create App ID ' + NSE, ' at /data/attributes/name'),
                 ('POST', 'bundleIdCapabilities', 409, 'ENTITY_ERROR.RELATIONSHIP.INVALID',
                  {'pointer': '/data/relationships/bundleId'}, 'Create push capability', ' at /data/relationships/bundleId'),
                 ('POST', 'certificates', 400, 'ENTITY_ERROR', {}, 'Create development certificate', '')]
        for method, kind, status, code, source, step, place in cases:
            with self.subTest(kind=kind, method=method):
                self.world.deny = {(method, kind): (status, [{'code': code, 'source': source, 'title': 'SENSITIVE',
                                                              'detail': 'SENSITIVE', 'id': 'SENSITIVE'}])}
                shown = self.stops(f'(HTTP {status}, {code}{place})')
                self.assertIn(f'Stopped: {step}: Apple', shown)
                self.assertNotIn('SENSITIVE', shown)
        # A definite refusal needs no RETRY, which would hang this run.
        self.world.deny = {}
        self.succeeds()
        self.assertEqual(sorted(self.world.posts), ['bundleIdCapabilities', 'bundleIds', 'certificates'])

    def test_refused_preflight_keeps_the_saved_key(self):
        """The owner's first run: Apple refused the capabilities read, after the signing key was made."""
        self.world.bundles = [{'id': 'a', 'identifier': APP, 'seedId': TEAM},
                              {'id': 'b', 'identifier': NSE, 'seedId': TEAM}]
        self.world.capabilities = [{'capabilityType': 'PUSH_NOTIFICATIONS'}]
        self.world.deny = {('GET', 'bundleIdCapabilities'): (400, [{'code': 'PARAMETER_ERROR.ILLEGAL'}])}
        shown = self.stops('Read capabilities: Apple refused the request. (HTTP 400, PARAMETER_ERROR.ILLEGAL)')
        self.assertNotIn('SETUP', shown)
        self.assertEqual(self.world.posts, [])
        folder = self.world.home / 'Library/Application Support/rho-mobile-signing'
        saved = lambda: ((folder / 'signing-key.pem').read_bytes(), (self.world.root / 'keychain').read_text())
        before = saved()
        self.assertFalse((folder / 'state.json').exists())
        self.world.deny = {}
        self.succeeds()
        self.assertEqual(saved(), before)
        self.assertEqual(self.world.posts, ['certificates'])

    def test_refusal_shows_nothing_unexpected(self):
        canary = 'CANARY'
        bodies = [b'', b'<html>CANARY', b'[]', b'null', b'\xff', b'[' * 60000, b'{"errors": "CANARY"}',
                  b'{"errors": [null, 7, "CANARY", {"code": ["CANARY"], "source": "CANARY"}]}']
        for code in (canary, 'CANARY_9', 'canary_x', 'CANARY_X\n', '\x1b[31mCANARY_X', 'CANARY_' + 'X' * 100, 'ENTITY_ERROR.' + PHONE,
                     'ENTITY_ERROR.canary', 'ENTITY_ERROR.CANARY ', PHONE, None):
            bodies.append(json.dumps({'errors': [{'code': code, 'title': canary, 'detail': canary}]}).encode())
        for body in bodies:
            with self.subTest(body=body[:60]):
                self.world.deny = {('GET', 'devices'): (400, body)}
                shown = self.stops('Read devices: Apple refused the request. (HTTP 400, ')
                self.assertNotIn('canary', shown.lower())
                self.assertNotIn(PHONE, shown)
        for source in ({'parameter': canary}, {'pointer': '/data/attributes/' + canary}, {'pointer': '/Users/' + canary},
                       {'pointer': [canary]}, {'parameter': {}}, {'pointer': '/data/attributes/name\nCANARY'}):
            with self.subTest(source=source):
                self.world.deny = {('GET', 'devices'): (400, [{'code': 'ENTITY_ERROR', 'source': source}])}
                self.assertNotIn(canary, self.stops('(HTTP 400, ENTITY_ERROR)'))
        self.assertEqual(self.world.posts, [])

    def test_unclear_answers_are_never_repeated_blindly(self):
        for status, body in ((500, b'{}'), (408, b'{}'), (302, b'{}'), (201, b'{}'), (201, b'[]'), (201, b'cut')):
            with self.subTest(status=status, body=body):
                self.world.deny = {('POST', 'certificates'): (status, body)}
                answers = {'not there: ': 'RETRY'}
                self.stops('Create development certificate: no clear answer from Apple', answers)
                self.stops('Stopped before a repeat request', {'not there: ': ''})

    def test_lost_response_is_found_not_repeated(self):
        self.world.vanish = {'certificates'}
        self.stops('no clear answer from Apple')
        self.world.vanish = set()
        self.succeeds()
        self.assertEqual(self.world.posts.count('certificates'), 1)

    def test_lost_response_that_stays_missing_needs_the_owner(self):
        self.world.vanish = self.world.hide = {'certificates'}
        self.stops('no clear answer from Apple')
        self.stops('Stopped before a repeat request', {'not there: ': ''})
        self.assertEqual(self.world.posts.count('certificates'), 1)

    def test_lost_key_never_strands_another_certificate(self):
        self.succeeds()
        key = self.world.home / 'Library/Application Support/rho-mobile-signing/signing-key.pem'
        content = key.read_bytes()
        key.unlink()
        self.stops('saved signing key is missing', stored=SECRETS)
        key.write_bytes(content)
        (self.world.root / 'keychain').unlink()
        self.stops('lost its keychain password', stored=SECRETS)
        self.assertEqual(self.world.posts.count('certificates'), 1)

    def test_deleted_setup_folder_strands_no_certificate(self):
        self.world.edit_profile = lambda document: document.update(ProvisionedDevices=[])
        self.stops('lacks a registered iPhone')
        shutil.rmtree(self.world.home / 'Library/Application Support/rho-mobile-signing')
        self.stops('saved signing key is missing')
        self.assertEqual(self.world.posts.count('certificates'), 1)

    def test_certificate_made_by_xcode_needs_the_owner(self):
        self.world.stray = True
        self.stops('A new development certificate appeared')
        self.world.stray = False
        builds = lambda: sum('-allowProvisioningUpdates' in call[1] for call in self.calls())
        before = builds()
        self.stops('Stopped before running Xcode again', {'recognize it: ': ''})
        self.assertEqual(builds(), before)
        self.succeeds({'recognize it: ': 'EXPECTED'})
        self.succeeds()

    def test_renews_in_the_last_month_and_uses_the_newest(self):
        self.world.days = 20
        self.succeeds()
        self.world.days = 365
        renewed = self.succeeds()
        self.assertEqual(self.world.posts.count('certificates'), 2)
        self.world.certificates.reverse()
        again = self.succeeds()
        self.assertEqual(self.world.posts.count('certificates'), 2)
        self.assertEqual(self.identity(again), self.identity(renewed))
        self.assertEqual(self.identity(again), base64.b64decode(self.world.certificates[0]['certificateContent']))

    def identity(self, values):
        """The certificate inside a stored P12, opened with its stored password."""
        p12 = self.world.root / 'stored.p12'
        p12.write_bytes(base64.b64decode(values['IOS_DEVELOPMENT_P12_BASE64']))
        # macOS's own tool: a Homebrew OpenSSL lacks the older cipher that Apple's importer reads.
        pem = openssl('pkcs12', '-in', p12, '-nodes', '-passin', 'pass:' + values['IOS_DEVELOPMENT_P12_PASSWORD'],
                      path='/usr/bin/openssl')
        self.assertIn(b'PRIVATE KEY', pem)
        return openssl('x509', '-outform', 'DER', data=pem)

    def test_unusable_profiles_and_identities_reach_no_secret(self):
        edits = {'lacks this certificate': lambda d: d.update(DeveloperCertificates=[]),
                 'lacks a registered iPhone': lambda d: d.update(ProvisionedDevices=['other']),
                 'has expired': lambda d: d.update(ExpirationDate=datetime.datetime(2020, 1, 1)),
                 'prefix or team mismatch': lambda d: d.update(TeamIdentifier=['OTHER']),
                 'incorrect profile application': lambda d: d['Entitlements'].update({'application-identifier': TEAM + '.*'}),
                 'wrong profile signing mode': lambda d: d['Entitlements'].update({'get-task-allow': False}),
                 'does not authorize both groups': lambda d: d['Entitlements'].update({'keychain-access-groups': []}),
                 'incorrect profile APS': lambda d: 'aps-environment' in d['Entitlements'] and d['Entitlements'].update(
                     {'aps-environment': 'production'})}
        for reason, edit in edits.items():
            with self.subTest(reason=reason):
                self.world.edit_profile = edit
                self.stops(reason)
        self.world.edit_profile = lambda document: None
        for failure, reason in (('untrusted', 'does not trust the new certificate'),
                                ('offline', 'Xcode did not accept the profile offline')):
            with self.subTest(failure=failure):
                self.fail_tool(failure)
                self.stops(reason)

    def test_team_preflight_stops_before_changes(self):
        phone = self.world.devices
        self.world.devices = [dict(phone[0], deviceClass='IPAD')]
        self.stops('No enabled iPhone is registered')
        self.world.devices = phone
        self.world.bundles = [{'id': 'a', 'identifier': APP, 'seedId': 'OLDPREFIX1'}]
        self.world.someone_elses_certificate()
        self.stops('do not share one team prefix')
        self.assertEqual(self.world.posts, [])

    def test_github_preflight(self):
        repo = 'repos/matthewyjiang/rho-mobile'
        environment = repo + '/environments/ios-signing'
        original = self.world.github()['get']
        one = lambda kind, name: {'total_count': 1, kind: [{'name': name}]}
        cases = [('user', {'login': 'other'}, 'Sign in to GitHub'),
                 (repo, dict(original[repo], permissions={'admin': False}), 'Admin access'),
                 (repo + '/branches/main', {'protected': False}, 'not protected'),
                 (environment, {'deployment_branch_policy': None}, 'custom branch policy'),
                 ('variables', one('variables', 'IOS_SIGNING_ENABLED'), 'Signing is enabled'),
                 ('secrets', one('secrets', 'IOS_ASC_KEY_P8'), 'exists at repository level'),
                 (environment + '/secrets', one('secrets', 'OTHER'), 'does not know'),
                 (environment + '/secrets', one('secrets', 'IOS_ASC_KEY_P8'), 'this Mac did not store')]
        for rules in ([], [('*', 'branch')], [('main', 'tag')], [('main', 'branch'), ('v*', 'tag')]):
            cases.append((environment + '/deployment-branch-policies',
                          {'branch_policies': [{'name': name, 'type': kind} for name, kind in rules]}, 'only the main branch'))
        for path, value, reason in cases:
            with self.subTest(reason=reason, value=value):
                self.world.change(path, value)
                self.stops(reason)
                self.world.github(get=original)
        self.assertEqual(self.world.posts, [])

    def test_partial_store_is_repaired_by_a_rerun(self):
        self.fail_tool('IOS_DEVELOPMENT_P12_PASSWORD')
        self.stops('did not confirm IOS_DEVELOPMENT_P12_PASSWORD', stored={
            'IOS_ASC_KEY_P8', 'IOS_ASC_KEY_ID', 'IOS_ASC_ISSUER_ID', 'IOS_DEVELOPMENT_TEAM', 'IOS_DEVELOPMENT_P12_BASE64'})
        self.fail_tool('')
        self.identity(self.succeeds())

    def test_refuses_piped_input(self):
        driver = DRIVER.format(scripts=str(SCRIPTS), tools='/nonexistent', port=self.world.port)
        result = subprocess.run([sys.executable, '-I', '-B', '-c', driver], input=b'', capture_output=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn(b'in a Terminal window', result.stderr)


if __name__ == '__main__':
    unittest.main()
