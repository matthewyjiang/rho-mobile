"""Can stock tools sign a stub build in a throwaway HOME? Everything here is fake."""
import datetime, os, plistlib, re, subprocess, tempfile, uuid
from pathlib import Path

TEAM, APP, SSL = 'FAKETEAM01', 'com.example.fixture', '/usr/bin/openssl'
w = Path(tempfile.mkdtemp())
text = (Path(__file__).parent/'probe.py').read_text()
cnf = text.split("write_text('''")[1].split("''')")[0]


def run(*a, ok=True, data=None, env=None, fds=()):
    r = subprocess.run([str(x) for x in a], input=data, capture_output=True, env=env, pass_fds=fds)
    if ok and r.returncode:
        raise SystemExit(f'failed {a[:3]}: {r.stderr[-1500:]}')
    return r


# Encrypted key, CSR, P12 with every passphrase on stdin.
run(SSL, 'genrsa', '-aes256', '-passout', 'stdin', '-out', w/'key.pem', '2048', data=b'keypass\n')
print('key header', (w/'key.pem').read_text().splitlines()[:2])
(w/'c.cnf').write_text(cnf)
run(SSL, 'req', '-new', '-sha256', '-key', w/'key.pem', '-passin', 'stdin', '-config', w/'c.cnf', '-out', w/'csr',
    '-subj', f'/UID=FAKEUSER01/CN=Apple Development: Fixture (FAKEUSER01)/OU={TEAM}/O=Fixture/C=US', data=b'keypass\n')
run(SSL, 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', w/'ca.key', '-out', w/'ca.pem', '-days', '30',
    '-config', w/'c.cnf', '-extensions', 'ca', '-subj', '/CN=Fixture WWDR/OU=G3/O=Fixture/C=US')
run(SSL, 'x509', '-req', '-in', w/'csr', '-CA', w/'ca.pem', '-CAkey', w/'ca.key', '-CAcreateserial', '-days', '20',
    '-extfile', w/'c.cnf', '-extensions', 'leaf', '-out', w/'d.pem')
der = run(SSL, 'x509', '-in', w/'d.pem', '-outform', 'DER').stdout
r = run(SSL, 'pkcs12', '-export', '-inkey', w/'key.pem', '-in', w/'d.pem', '-passin', 'stdin', '-passout', 'stdin',
        data=b'keypass\np12pass\n', ok=False)
print('pkcs12 to stdout', r.returncode, len(r.stdout), r.stderr[-300:])
(w/'d.p12').write_bytes(r.stdout)
for pw in (b'p12pass', b'keypass'):
    print('p12 opens with', pw, run(SSL, 'pkcs12', '-in', w/'d.p12', '-nokeys', '-passin', 'stdin', data=pw + b'\n', ok=False).returncode)
run(SSL, 'ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', w/'ec1')
p8 = run(SSL, 'pkcs8', '-topk8', '-nocrypt', '-in', w/'ec1').stdout
rd, wr = os.pipe(); os.write(wr, p8); os.close(wr)
sig = run(SSL, 'dgst', '-sha256', '-sign', f'/dev/fd/{rd}', data=b'jwt', fds=(rd,), ok=False)
print('ES256 via /dev/fd', sig.returncode, len(sig.stdout), sig.stderr[-200:])

run('sudo', 'security', 'add-trusted-cert', '-d', '-r', 'trustRoot', '-k', '/Library/Keychains/System.keychain', w/'ca.pem')
before = run('security', 'list-keychains', '-d', 'user').stdout

# A minimal XML project: one C file, one target.
proj = w/'p/Stub.xcodeproj'; proj.mkdir(parents=True)
(w/'p/main.c').write_text('int main(void) { return 0; }\n')
cfg = lambda i, s: {'isa': 'XCBuildConfiguration', 'name': 'Release', 'buildSettings': s}
objs = {
    'P': {'isa': 'PBXProject', 'buildConfigurationList': 'PL', 'compatibilityVersion': 'Xcode 14.0', 'mainGroup': 'G', 'targets': ['T'],
          'projectDirPath': '', 'projectRoot': '', 'developmentRegion': 'en', 'knownRegions': ['en']},
    'G': {'isa': 'PBXGroup', 'children': ['F', 'A'], 'sourceTree': '<group>'},
    'F': {'isa': 'PBXFileReference', 'lastKnownFileType': 'sourcecode.c.c', 'path': 'main.c', 'sourceTree': '<group>'},
    'A': {'isa': 'PBXFileReference', 'explicitFileType': 'wrapper.application', 'path': 'Stub.app', 'sourceTree': 'BUILT_PRODUCTS_DIR'},
    'B': {'isa': 'PBXBuildFile', 'fileRef': 'F'},
    'S': {'isa': 'PBXSourcesBuildPhase', 'buildActionMask': '2147483647', 'files': ['B'], 'runOnlyForDeploymentPostprocessing': '0'},
    'T': {'isa': 'PBXNativeTarget', 'name': 'Stub', 'productName': 'Stub', 'productType': 'com.apple.product-type.application',
          'productReference': 'A', 'buildConfigurationList': 'TL', 'buildPhases': ['S'], 'buildRules': [], 'dependencies': []},
    'PL': {'isa': 'XCConfigurationList', 'buildConfigurations': ['PC'], 'defaultConfigurationName': 'Release'},
    'TL': {'isa': 'XCConfigurationList', 'buildConfigurations': ['TC'], 'defaultConfigurationName': 'Release'},
    'PC': cfg('PC', {}),
    'TC': cfg('TC', {'SDKROOT': 'iphoneos', 'IPHONEOS_DEPLOYMENT_TARGET': '26.0', 'PRODUCT_NAME': 'Stub', 'GENERATE_INFOPLIST_FILE': 'YES',
                     'CODE_SIGN_STYLE': 'Automatic', 'TARGETED_DEVICE_FAMILY': '1', 'CODE_SIGN_IDENTITY': 'Apple Development'}),
}
ids = {k: f'{i:024X}' for i, k in enumerate(objs, 1)}
def sub(v):
    if isinstance(v, dict): return {k: (x if k in ('isa', 'name', 'path') else sub(x)) for k, x in v.items()}
    if isinstance(v, list): return [sub(x) for x in v]
    return ids.get(v, v)
(proj/'project.pbxproj').write_bytes(plistlib.dumps({'archiveVersion': '1', 'classes': {}, 'objectVersion': '56',
    'objects': {ids[k]: sub(v) for k, v in objs.items()}, 'rootObject': ids['P']}))
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)

for variant in ('HOME', 'HOME+CFFIXED'):
    home = w/('home-' + variant); (home/'Library/Preferences').mkdir(parents=True); (home/'Library/Keychains').mkdir()
    env = dict(os.environ, HOME=str(home))
    if 'CF' in variant: env['CFFIXED_USER_HOME'] = str(home)
    kc = home/'signing.keychain-db'
    script = '\n'.join([f'create-keychain -p kcpass "{kc}"', f'list-keychains -d user -s "{kc}"', f'unlock-keychain -p kcpass "{kc}"',
        f'set-keychain-settings "{kc}"', f'import "{w/"d.p12"}" -k "{kc}" -P p12pass -T /usr/bin/codesign',
        f'set-key-partition-list -S apple-tool:,apple:,codesign: -s -k kcpass "{kc}"']) + '\n'
    r = run('security', '-i', data=script.encode(), env=env, ok=False)
    print(f'=== {variant} security -i', r.returncode, r.stderr[-400:])
    print('isolated list', run('security', 'list-keychains', '-d', 'user', env=env).stdout)
    print('real list unchanged', run('security', 'list-keychains', '-d', 'user').stdout == before)
    print(run('security', 'find-identity', '-v', '-p', 'codesigning', env=env, ok=False).stdout.decode())
    profiles = home/'Library/Developer/Xcode/UserData/Provisioning Profiles'; profiles.mkdir(parents=True)
    for managed in (True, False):
        for bundle, aps in ((APP, True), (APP + '.notifications', False)):
            for old in profiles.iterdir(): old.unlink()
            u = str(uuid.uuid4())
            groups = [f'$(AppIdentifierPrefix){bundle}', f'$(AppIdentifierPrefix){APP}.shared']
            ent = {'application-identifier': f'{TEAM}.{bundle}', 'com.apple.developer.team-identifier': TEAM, 'get-task-allow': True,
                   'keychain-access-groups': [f'{TEAM}.*']}
            want = {'keychain-access-groups': groups}
            if aps: ent['aps-environment'] = want['aps-environment'] = 'development'
            (w/'x.plist').write_bytes(plistlib.dumps({'AppIDName': 'fixture', 'ApplicationIdentifierPrefix': [TEAM], 'CreationDate': now,
                'Platform': ['iOS', 'xrOS', 'visionOS'], 'IsXcodeManaged': managed, 'DeveloperCertificates': [der], 'Entitlements': ent,
                'ExpirationDate': now + datetime.timedelta(days=15), 'Name': f'iOS Team Provisioning Profile: {bundle}',
                'ProvisionedDevices': ['00008110-000000000000001E'], 'TeamIdentifier': [TEAM], 'TeamName': 'Fixture', 'TimeToLive': 15,
                'UUID': u, 'Version': 1}))
            run(SSL, 'smime', '-sign', '-nodetach', '-binary', '-outform', 'DER', '-in', w/'x.plist', '-signer', w/'d.pem', '-inkey', w/'key.pem',
                '-passin', 'stdin', '-certfile', w/'ca.pem', '-out', profiles/f'{u}.mobileprovision', data=b'keypass\n')
            decoded = run('security', 'cms', '-D', data=(profiles/f'{u}.mobileprovision').read_bytes(), ok=False)
            print('cms from stdin', decoded.returncode, b'IsXcodeManaged' in decoded.stdout)
            (w/'p/stub.entitlements').write_bytes(plistlib.dumps(want))
            out = w/f'out-{variant}-{managed}-{bundle}'
            r = run('xcodebuild', 'build', '-project', proj, '-target', 'Stub', '-configuration', 'Release', '-sdk', 'iphoneos',
                    f'SYMROOT={out}', f'OBJROOT={out}/obj', f'DEVELOPMENT_TEAM={TEAM}', f'PRODUCT_BUNDLE_IDENTIFIER={bundle}',
                    'CODE_SIGN_ENTITLEMENTS=stub.entitlements', env=env, ok=False)
            lines = [l for l in (r.stdout + r.stderr).decode().splitlines() if re.search(r'error:|Provisioning Profile:|Signing Identity:|\*\* ', l)]
            print(f'=== {variant} managed={managed} {bundle} exit={r.returncode}\n' + '\n'.join(dict.fromkeys(lines)))
            print('embedded', [p.name for p in out.rglob('embedded.mobileprovision')])

# Password round trip through security -i, no value in argv.
kc = w/'store.keychain-db'
run('security', '-i', data=f'create-keychain -p kc "{kc}"\nadd-generic-password -a acct -s svc -w deadbeef "{kc}"\n'.encode())
r = run('security', 'find-generic-password', '-a', 'acct', '-s', 'svc', '-w', kc, ok=False)
print('password readback', r.returncode, r.stdout)
print('missing password rc', run('security', 'find-generic-password', '-a', 'none', '-s', 'svc', '-w', kc, ok=False).returncode)
print('failed command in security -i rc', run('security', '-i', data=b'unlock-keychain -p x /nonexistent\n', ok=False).returncode)
print('python', run('/usr/bin/python3', '--version').stdout)
