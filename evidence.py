"""mac_bootstrap.py's own tests with the real macOS security, codesign, LibreSSL and an unsigned Xcode build.

Apple, GitHub and Xcode provisioning stay fake: Xcode refuses profiles Apple did not sign."""
import os, subprocess, sys, unittest
from pathlib import Path
sys.path.insert(0, 'src/scripts')
import test_mac_bootstrap as t

t.TIMEOUT = 600
t.CONFIG += '1.2.840.113635.100.6.1.2=critical,DER:0500\n1.2.840.113635.100.6.1.12=critical,DER:0500\n'
t.TOOL = t.TOOL.replace("def gh(args):", '''def real_security(a):
    if 'untrusted' in fail and a[0] == 'find-identity':
        return
    r = subprocess.run(['/usr/bin/security', *a], input=data, capture_output=True)
    sys.stdout.buffer.write(r.stdout); sys.stderr.buffer.write(r.stderr); sys.exit(r.returncode)

def real_xcodebuild(a):
    if a == ['-version'] or 'CODE_SIGNING_ALLOWED=NO' in a:
        r = subprocess.run(['/usr/bin/xcodebuild', *a], input=data, capture_output=True)
        open(world / 'xcode-output', 'ab').write(r.stdout + r.stderr)
        sys.stdout.buffer.write(r.stdout); sys.exit(r.returncode)
    settings = dict(x.split('=', 1) for x in a if re.match('[A-Z_]+=', x))
    xcodebuild(a)
    # A real build of the stub, signed by the real codesign with the isolated keychain's identity.
    out = Path(settings['SYMROOT'])
    app = out / 'Release-iphoneos/Stub.app'
    keep = {n: (app / n).read_bytes() for n in ('embedded.mobileprovision', 'claims')}
    r = subprocess.run(['/usr/bin/xcodebuild', *[x for x in a if not x.startswith('-a')
        and x not in (a[a.index('-authenticationKeyPath') + 1:][:1] if '-authenticationKeyPath' in a else [])
        and not re.fullmatch('[A-Z0-9]{10}|[0-9a-f-]{36}', x)], 'CODE_SIGNING_ALLOWED=NO'], capture_output=True)
    if r.returncode: open(world / 'xcode-output', 'ab').write(r.stdout + r.stderr); sys.exit(65)
    (world / 'entitlements').write_bytes(keep.pop('claims')); (app / 'claims').unlink()
    (app / 'embedded.mobileprovision').write_bytes(keep['embedded.mobileprovision'])
    r = subprocess.run(['/usr/bin/codesign', '-s', 'Apple Development', '--entitlements', str(world / 'entitlements'), '--generate-entitlement-der', str(app)], capture_output=True)
    print(r.stderr.decode()[-300:], file=open(world / 'codesign-output', 'a'))
    if r.returncode: sys.exit(65)

def real_codesign(a):
    r = subprocess.run(['/usr/bin/codesign', *a], capture_output=True)
    sys.stdout.buffer.write(r.stdout); sys.exit(r.returncode)

def gh(args):''').replace("lambda a: security(a, data), 'xcodebuild': xcodebuild, 'codesign': codesign",
                          "real_security, 'xcodebuild': real_xcodebuild, 'codesign': real_codesign")
base = t.World.__init__


def init(self, root):
    base(self, root)
    subprocess.run(['sudo', 'security', 'add-trusted-cert', '-d', '-r', 'trustRoot', '-k', '/Library/Keychains/System.keychain', root / 'ca.pem'], check=True)
    # A login keychain inside the fixture's home.
    (self.home / 'Library/Preferences').mkdir(parents=True); (self.home / 'Library/Keychains').mkdir()
    k = self.home / 'Library/Keychains/fixture.keychain-db'
    env = dict(os.environ, HOME=str(self.home))
    for a in (['create-keychain', '-p', 'x', k], ['list-keychains', '-d', 'user', '-s', k], ['default-keychain', '-d', 'user', '-s', k],
              ['unlock-keychain', '-p', 'x', k], ['set-keychain-settings', k]):
        subprocess.run(['/usr/bin/security', *a], check=True, env=env)


t.World.__init__ = init


class Mac(t.Setup):
    def hidden_password(self):
        k = self.world.home / 'Library/Keychains/fixture.keychain-db'
        return subprocess.run(['/usr/bin/security', 'find-generic-password', '-a', 'rho-mobile', '-w', k], capture_output=True, text=True, check=True).stdout.strip()

    def test_first_run_stores_usable_values_and_leaks_none(self):
        listed = lambda: subprocess.run(['/usr/bin/security', 'list-keychains'], capture_output=True).stdout
        before, succeeds = listed(), self.succeeds

        # The base test reads the fake keychain file; give it the real item's value.
        def run():
            values = succeeds()
            (self.world.root / 'keychain').write_text(self.hidden_password())
            return values
        self.succeeds = run
        super().test_first_run_stores_usable_values_and_leaks_none()
        self.assertEqual(listed(), before)
        self.assertEqual(len(self.hidden_password()), 64)

    def test_refused_preflight_keeps_the_saved_key(self):
        """The base test, comparing the real keychain item instead of the fake one's file."""
        w = self.world
        w.bundles = [{'id': 'a', 'identifier': t.APP, 'seedId': t.TEAM}, {'id': 'b', 'identifier': t.NSE, 'seedId': t.TEAM}]
        w.capabilities = [{'capabilityType': 'PUSH_NOTIFICATIONS'}]
        w.deny = {('GET', 'bundleIdCapabilities'): (400, [{'code': 'PARAMETER_ERROR.ILLEGAL'}])}
        self.stops('Read capabilities: Apple refused the request. (HTTP 400, PARAMETER_ERROR.ILLEGAL)')
        key = w.home / 'Library/Application Support/rho-mobile-signing/signing-key.pem'
        before = key.read_bytes(), self.hidden_password()
        self.assertEqual(w.posts, [])
        w.deny = {}
        self.succeeds()
        self.assertEqual((key.read_bytes(), self.hidden_password()), before)
        self.assertEqual(w.posts, ['certificates'])

    def test_lost_key_never_strands_another_certificate(self):
        self.succeeds()
        key = self.world.home / 'Library/Application Support/rho-mobile-signing/signing-key.pem'
        content = key.read_bytes(); key.unlink()
        self.stops('saved signing key is missing', stored=t.SECRETS)
        key.write_bytes(content)
        subprocess.run(['/usr/bin/security', 'delete-generic-password', '-a', 'rho-mobile', self.world.home / 'Library/Keychains/fixture.keychain-db'], check=True, capture_output=True)
        self.stops('lost its keychain password', stored=t.SECRETS)

    def tearDown(self):
        for n in ('xcode-output', 'codesign-output'):
            p = self.world.root / n
            if p.exists() and self._testMethodName.startswith(('test_first', 'test_rerun')):
                print('---', n, p.read_text(errors='replace')[-700:])


if __name__ == '__main__':
    suite = unittest.TestSuite(Mac(n) for n in (
        'test_first_run_stores_usable_values_and_leaks_none', 'test_refused_preflight_keeps_the_saved_key'))
    ok = unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful()
    sys.exit(not ok)
