"""Which development profiles does an offline archive accept? Everything here is fake."""
import datetime, hashlib, os, plistlib, re, shutil, subprocess, tempfile, uuid
from pathlib import Path

TEAM = 'FAKETEAM01'
APP = 'com.example.fixture'
w = Path(tempfile.mkdtemp())
SSL = '/usr/bin/openssl'


def run(*a, ok=True, **k):
    r = subprocess.run([str(x) for x in a], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **k)
    if ok and r.returncode:
        print(r.stdout[-3000:])
        raise SystemExit(f'failed: {a[0]} {a[1]}')
    return r


print(run('xcodebuild', '-version').stdout, run(SSL, 'version').stdout, run('sw_vers').stdout)
(w / 'c.cnf').write_text('''[req]
distinguished_name=dn
[dn]
[ca]
basicConstraints=critical,CA:TRUE
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
[leaf]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
1.2.840.113635.100.6.1.2=critical,DER:0500
1.2.840.113635.100.6.1.12=critical,DER:0500
''')
run(SSL, 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', w/'ca.key', '-out', w/'ca.pem', '-days', '30',
    '-config', w/'c.cnf', '-extensions', 'ca', '-subj', '/CN=Fixture WWDR/OU=G3/O=Fixture/C=US')
run(SSL, 'req', '-new', '-newkey', 'rsa:2048', '-nodes', '-keyout', w/'d.key', '-out', w/'d.csr', '-config', w/'c.cnf',
    '-subj', f'/UID=FAKEUSER01/CN=Apple Development: Fixture (FAKEUSER01)/OU={TEAM}/O=Fixture/C=US')
run(SSL, 'x509', '-req', '-in', w/'d.csr', '-CA', w/'ca.pem', '-CAkey', w/'ca.key', '-CAcreateserial', '-days', '20',
    '-extfile', w/'c.cnf', '-extensions', 'leaf', '-out', w/'d.pem')
run(SSL, 'x509', '-in', w/'d.pem', '-outform', 'DER', '-out', w/'d.der')
run(SSL, 'pkcs12', '-export', '-inkey', w/'d.key', '-in', w/'d.pem', '-certfile', w/'ca.pem', '-out', w/'d.p12', '-passout', 'pass:fixture')
run('sudo', 'security', 'add-trusted-cert', '-d', '-r', 'trustRoot', '-k', '/Library/Keychains/System.keychain', w/'ca.pem')
kc = w/'fixture.keychain-db'
run('security', 'create-keychain', '-p', 'x', kc)
run('security', 'list-keychains', '-d', 'user', '-s', kc)
run('security', 'unlock-keychain', '-p', 'x', kc)
run('security', 'import', w/'d.p12', '-k', kc, '-P', 'fixture', '-T', '/usr/bin/codesign')
run('security', 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s', '-k', 'x', kc)
print(run('security', 'find-identity', '-v', '-p', 'codesigning', kc).stdout)

if not shutil.which('xcodegen'):
    run('brew', 'install', 'xcodegen')
p = w/'p'
(p/'App').mkdir(parents=True); (p/'Ext').mkdir()
(p/'App/main.swift').write_text('import UIKit\nUIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, nil)\n')
(p/'Ext/S.swift').write_text('import UserNotifications\nclass S: UNNotificationServiceExtension {}\n')
(p/'project.yml').write_text(f'''
name: Fix
options: {{deploymentTarget: {{iOS: "26.0"}}}}
settings: {{base: {{SWIFT_VERSION: "5.0", GENERATE_INFOPLIST_FILE: YES, CURRENT_PROJECT_VERSION: "1", MARKETING_VERSION: "1.0"}}}}
targets:
  App:
    type: application
    platform: iOS
    sources: [App]
    dependencies: [{{target: Ext, embed: true}}]
    settings: {{base: {{PRODUCT_BUNDLE_IDENTIFIER: {APP}}}}}
    entitlements: {{path: App/App.entitlements, properties: {{aps-environment: development, keychain-access-groups: ["$(AppIdentifierPrefix){APP}", "$(AppIdentifierPrefix){APP}.shared"]}}}}
  Ext:
    type: app-extension
    platform: iOS
    sources: [Ext]
    info: {{path: Ext/Info.plist, properties: {{NSExtension: {{NSExtensionPointIdentifier: com.apple.usernotifications.service, NSExtensionPrincipalClass: "$(PRODUCT_MODULE_NAME).S"}}}}}}
    settings: {{base: {{PRODUCT_BUNDLE_IDENTIFIER: {APP}.notifications}}}}
    entitlements: {{path: Ext/Ext.entitlements, properties: {{keychain-access-groups: ["$(AppIdentifierPrefix){APP}.notifications", "$(AppIdentifierPrefix){APP}.shared"]}}}}
schemes: {{App: {{build: {{targets: {{App: all}}}}}}}}
''')
run('xcodegen', 'generate', '--spec', p/'project.yml')
profiles = Path.home()/'Library/Developer/Xcode/UserData/Provisioning Profiles'
profiles.mkdir(parents=True, exist_ok=True)
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)


def install(managed, named):
    for old in profiles.iterdir():
        old.unlink()
    names = []
    for bundle, aps in [(APP, True), (APP + '.notifications', False)]:
        u = str(uuid.uuid4())
        name = f'iOS Team Provisioning Profile: {bundle}' if named == 'team' else f'rho fixture {bundle}'
        ent = {'application-identifier': f'{TEAM}.{bundle}', 'com.apple.developer.team-identifier': TEAM,
               'get-task-allow': True, 'keychain-access-groups': [f'{TEAM}.*', 'com.apple.token']}
        if aps:
            ent['aps-environment'] = 'development'
        d = {'AppIDName': 'fixture', 'ApplicationIdentifierPrefix': [TEAM], 'CreationDate': now,
             'Platform': ['iOS', 'xrOS', 'visionOS'], 'DeveloperCertificates': [(w/'d.der').read_bytes()],
             'Entitlements': ent, 'ExpirationDate': now + datetime.timedelta(days=15), 'Name': name,
             'ProvisionedDevices': ['00008110-000000000000001E'], 'TeamIdentifier': [TEAM], 'TeamName': 'Fixture',
             'TimeToLive': 15, 'UUID': u, 'Version': 1}
        if managed is not None:
            d['IsXcodeManaged'] = managed
        (w/'x.plist').write_bytes(plistlib.dumps(d))
        run(SSL, 'smime', '-sign', '-nodetach', '-binary', '-outform', 'DER', '-in', w/'x.plist', '-signer', w/'d.pem',
            '-inkey', w/'d.key', '-certfile', w/'ca.pem', '-out', profiles/f'{u}.mobileprovision')
        assert plistlib.loads(run('security', 'cms', '-D', '-i', profiles/f'{u}.mobileprovision').stdout.encode())['UUID'] == u
        names.append(name)
    return names


def attempt(label, managed, named, style):
    names = install(managed, named)
    args = ['xcodebuild', 'archive', '-project', p/'Fix.xcodeproj', '-scheme', 'App', '-configuration', 'Release',
            '-destination', 'generic/platform=iOS', '-archivePath', w/f'{label}.xcarchive', '-derivedDataPath', w/f'dd-{label}',
            f'DEVELOPMENT_TEAM={TEAM}', f'CODE_SIGN_STYLE={style}']
    if style == 'Manual':
        # Target-specific names through a bundle-ID-derived setting.
        prefix = names[0][:-len(APP)]
        args += [f'PROVISIONING_PROFILE_SPECIFIER={prefix}$(PRODUCT_BUNDLE_IDENTIFIER)', 'CODE_SIGN_IDENTITY=Apple Development']
    r = run(*args, ok=False, timeout=600)
    print(f'=== {label}: managed={managed} name={named} style={style} exit={r.returncode}')
    lines = [l for l in r.stdout.splitlines() if re.search(r'error:|Provisioning Profile:|Signing Identity:|ARCHIVE', l)]
    print('\n'.join(dict.fromkeys(lines)))
    a = w/f'{label}.xcarchive/Products/Applications/App.app'
    if r.returncode == 0:
        print(run('codesign', '-d', '--entitlements', '-', '--xml', a, ok=False).stdout[-900:])


attempt('auto-managed-team', True, 'team', 'Automatic')
attempt('auto-unmanaged-named', False, 'named', 'Automatic')
attempt('auto-absent-named', None, 'named', 'Automatic')
attempt('auto-managed-named', True, 'named', 'Automatic')
attempt('auto-unmanaged-team', False, 'team', 'Automatic')
attempt('manual-unmanaged-named', False, 'named', 'Manual')
attempt('manual-managed-named', True, 'named', 'Manual')
