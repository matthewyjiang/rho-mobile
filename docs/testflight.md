# TestFlight releases

The TestFlight workflow (`.github/workflows/testflight.yml`) builds the app and uploads it for testers.

| Run | Result |
| --- | --- |
| Pull request matching the workflow paths | An unsigned archive, with no signing secrets or deployment environment |
| Push to protected `main` | An upload for internal testers; external delivery is also possible if configured |
| Manual run on `main` | An upload for internal testers, and for the external group with `testers` on |
| Manual run on `main` with `upload` and `testers` both off | A signed and checked export, with no upload |

Uploads happen only on the upstream repository, only from `main`, and only while the repository variable `IOS_SIGNING_ENABLED` is `true`. The run number and attempt give the build number, such as `12.1`. The commit subject gives What to Test.

## Set up internal signing on a Mac

If the workflow is already on `main` but disabled, no setup merge is needed. Freeze `main` and drain runs before import. Keep signing off through import and maintain the freeze through signed export verification without upload.

### Now: local only

Use a private Mac, not an agent or recorded terminal. Keep credentials out of chat, screenshots, command lines, shell history and logs. In Finder, create a private, unsynced `RhoSigning` folder in your home folder, outside any checkout. Use copies, not links. Keep encrypted backups separately.

1. **Team key.** Copy the App Store Connect **team** API key there as `team.p8` (not an APNs key). Match its Key ID and Issuer ID in Users and Access → Integrations. Confirm existing cloud signing, upload and tester access, and distribution provisioning for both targets.
2. **Profile pair.** Use one current, automatically signed Xcode **device development** build from the trusted project. In Products, reveal `rho.app` in Finder and copy it into `RhoSigning`. Not a simulator build or distribution export. The block below takes each `embedded.mobileprovision` from its own bundle, not the newest file in Xcode's cache.
3. **Identity.** Check the build's CodeSign details for both targets. In Keychain Access → My Certificates, expand the matching valid **Apple Development** certificate (compare fingerprint, not just name). Its private key must appear underneath. Export only that identity with its key as `development.p12` in the same folder. Save a strong, unique, nonempty single-line export password in a password manager.

In Xcode → Signing & Capabilities, inspect the matching managed profiles. Both must be current, include that certificate and a registered device, and allow debugging (`get-task-allow`). Team ID must equal both App ID prefixes. Check these suffixes after `TEAM_ID.`:

| Bundle | App ID and default Keychain group | Additional requirement |
| --- | --- | --- |
| Rho | `com.matthewyjiang.rho` | `aps-environment = development` |
| RhoNotifications | `com.matthewyjiang.rho.notifications` | Same team and identity |

Both must also allow `TEAM_ID.com.matthewyjiang.rho.shared` (a `TEAM_ID.*` Keychain allowance covers both groups). If anything is missing or ambiguous, stop. Obtain a matching device build and exportable identity through the team's normal Xcode provisioning process before continuing.

**Stop here until cutover is authorized.** Nothing needs to go to GitHub yet.

### Later: before writing any secret

1. Confirm `main` is protected (the workflow requires `ref_protected`) and only the maintainer can write. Restrict `ios-signing` to the **branch** `main` only: no tags, PR refs or other branches. There is no second reviewer or deployment approval. Accept that compromise of the sole writer's GitHub account could ship builds.
2. With `IOS_SIGNING_ENABLED` unset, freeze pushes and merges to `main`, dispatches and reruns. Drain queued and active runs. Inspect every workflow that can access the environment. Use disposable hosted runners with `altool` supporting `--api-key`, `--api-issuer` and `--wait` on the Mac.
3. Verify no current workflow reads the old secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` or `DEVELOPMENT_TEAM`. Check secret references, not just shell variable names. Only with explicit owner authorization, remove those four repository secrets before import. Stop if any remain accessible through organization scope. Never store the replacements at either scope.
4. Confirm `TESTFLIGHT_GROUP` is unset at all scopes: existing `testflight/*` tags can trigger external delivery even on push. Keep `testers` off. Check Test Information and the automatic **internal** group in App Store Connect.

### Import into `ios-signing` only

Use a clean local Terminal with tracing and debugging off, Python 3 and trusted GitHub CLI already authenticated to github.com with the intended account. Review the block first. Type each value only at its hidden prompt. Enter `IMPORT` at the final prompt **only** after the checks above; anything else cancels. This checks file presence and [Actions secret size](https://docs.github.com/en/actions/reference/limits), not credential validity.

```bash
python3 -I -W error - <<'PY'
import base64, getpass, os, subprocess, sys
from pathlib import Path

root = Path.home() / 'RhoSigning'
app = root / 'rho.app'
nse = app / 'PlugIns/RhoNotifications.appex'
scope = ['-R', 'matthewyjiang/rho-mobile', '--env', 'ios-signing']

def encoded(path):
    if not path.is_file() or path.is_symlink():
        sys.exit('Expected a regular file: ' + path.name)
    return base64.b64encode(path.read_bytes())

try:
    values = {
        'IOS_ASC_KEY_P8': encoded(root / 'team.p8'),
        'IOS_DEVELOPMENT_P12_BASE64': encoded(root / 'development.p12'),
        'IOS_APP_PROFILE_BASE64': encoded(app / 'embedded.mobileprovision'),
        'IOS_NSE_PROFILE_BASE64': encoded(nse / 'embedded.mobileprovision'),
    }
    for name in ('IOS_ASC_KEY_ID', 'IOS_ASC_ISSUER_ID', 'IOS_DEVELOPMENT_TEAM',
                 'IOS_DEVELOPMENT_P12_PASSWORD'):
        values[name] = getpass.getpass(name + ': ').encode()
    for name, data in values.items():
        if not data.strip() or len(data) > 48 * 1024:
            sys.exit(f'{name}: {len(data)} bytes; need nonblank, at most 48 KiB')
    if getpass.getpass('Overwrite ios-signing? Type IMPORT: ') != 'IMPORT':
        sys.exit('Cancelled')
    os.environ.pop('GH_DEBUG', None)
    os.environ['GH_HOST'] = 'github.com'
    for name, data in values.items():
        with subprocess.Popen(['gh', 'secret', 'set', name, *scope], stdin=subprocess.PIPE,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as gh:
            gh.stdin.write(data)
            gh.stdin.close()
            if gh.wait():
                sys.exit('Stopped at ' + name)
except (Exception, KeyboardInterrupt):
    sys.exit('Stopped; check local inputs and environment secret names')
PY
```

Confirm all eight names above (not values):

```bash
gh secret list -R matthewyjiang/rho-mobile --env ios-signing --json name --jq '.[].name'
```

Writes aren't atomic. On error, interruption or doubt, keep signing off and the freeze in place. Check access and inputs privately, then repeat the entire import after rechecking protections. Existing names don't prove the values are correct.

### Verify before any upload

After confirming all eight names, with owner authorization and the freeze still in place, set `IOS_SIGNING_ENABLED=true` as a repository variable. Allow only a manual TestFlight run on the reviewed `main` SHA with **`upload=false` and `testers=false`**. Upload defaults **on**. This signs and exports; it can update provisioning. Require successful development archive and distribution IPA checks for both targets, development then production APS for the app, and no upload or tester handoff.

If verification fails or is uncertain, keep the freeze and stop uploads. On success, reconfirm internal-only distribution, leave `IOS_SIGNING_ENABLED=true` and lift the freeze. Every subsequent protected `main` push, even a docs merge, attempts an upload. Check processing and internal availability in App Store Connect; export alone proves neither.

## Stop uploads

Unset `IOS_SIGNING_ENABLED`, stop pending runs, and disable access to the environment. Cancel or drain active runs, then check existing builds in App Store Connect before retrying an interrupted delivery. Restore only a reviewed protected workflow, never broad secrets or unchecked uploads.

## How a build is signed

1. Xcode archives Release offline with development signing and development APS.
2. Xcode exports one App Store IPA with automatic cloud signing. Provisioning updates are allowed only at this step.
3. The workflow checks the signature, profile, ID, and groups of both bundles, and that the app has production APS.
4. [Xcode's `altool`](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) uploads that same IPA with the team API key.

The workflow publishes no signing files.
