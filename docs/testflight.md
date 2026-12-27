# TestFlight releases

The TestFlight workflow (`.github/workflows/testflight.yml`) builds the app and uploads it for testers. Uploads start by hand; a merge to `main` uploads nothing and uses no Mac:

```bash
gh workflow run testflight.yml
```

| Run | Result |
| --- | --- |
| Pull request matching the workflow paths | The layout and signing-rule checks, on Linux. This workflow builds nothing |
| Manual run on `main` | An upload for internal testers, and for the external group with `testers` on |
| Manual run on `main` with `upload` and `testers` both off | A signed and checked export, with no upload |

Uploads happen only on the upstream repository, only from `main`, and only while the repository variable `IOS_SIGNING_ENABLED` is `true`. The run number and attempt give the build number, such as `12.1`. The commit subject gives What to Test.

Only this workflow uses macOS runners: one runs the app's XCTest (`RhoTests` and `RhoScreenTests`) in the iOS 26.5 Simulator, then another signs and uploads. If a test fails, nothing is signed or uploaded, and the run keeps the result bundle under Artifacts. No other workflow builds the iPhone app, so broken Swift on `main` shows up only at the next run. While signing is off, a run fails before it starts a Mac.

## Set up signing from a Mac

One command prepares the Apple team and stores the eight `ios-signing` environment secrets. It leaves signing off and uploads nothing.

You need:

- Xcode 26 or later with the iOS platform installed, opened once
- [GitHub CLI](https://cli.github.com), signed in as the repository owner
- An App Store Connect **team** API key, still named `AuthKey_<Key ID>.p8`, in Downloads. An Admin key is the safe choice: other roles need extra permissions for certificates, identifiers and profiles, and individual keys can't provision
- The Issuer ID from Users and Access → Integrations → Team Keys
- An iPhone [registered](https://developer.apple.com/account/resources/devices/list) with the team

Set `sha` to the full reviewed commit, then paste the block into a private Terminal window. It downloads that exact commit before running anything.

```bash
sha=REVIEWED_40_CHARACTER_COMMIT
(
  set -eu
  cd "$(mktemp -d)"
  git init -q
  git fetch -q --depth 1 https://github.com/matthewyjiang/rho-mobile.git "$sha"
  git checkout -q "$sha"
  /usr/bin/python3 -I -B scripts/mac_bootstrap.py
)
```

It asks for the Issuer ID, lists the Key IDs it found, and shows its plan. Nothing changes at Apple or GitHub until you type `SETUP`. Then it:

1. Registers `com.matthewyjiang.rho` and `com.matthewyjiang.rho.notifications` if missing, and enables push on the app if it's off. Enabling push invalidates the app's older profiles until they are renewed.
2. Creates an Apple Development certificate from a key made on the Mac, or reuses the one it made before.
3. Has Xcode create its managed development profiles, using a stub app for each bundle.
4. Signs both stubs again offline with automatic signing, as the release workflow does, and checks the claims, certificate and device.
5. Stores the eight secrets, only after every Apple step passes, and checks their names.

It never deletes, revokes, registers a device or changes a role. Xcode takes the API key's path, Key ID and Issuer ID as arguments, so other processes on the Mac can see those while it runs. They can't see the key or any password.

### If it stops

Rerun the same command. It reuses what exists, and it never repeats an Apple request with an unknown result unless you confirm that nothing was created. If it reports a permission problem, use an Admin team key. If Apple refuses a request, the last line gives the step, HTTP status and Apple's error code. It holds no credentials or account details, so you can share it.

`~/Library/Application Support/rho-mobile-signing` holds the encrypted signing key, with its password in the login keychain. Keep both: without them the certificate can't be reused.

If Xcode can't create a profile, its output is saved there as `xcode.log`. It can name your team and devices, so keep it private.

The certificate and profiles last about a year, and setup prints the first expiry date. To renew, turn signing off in the 30 days before that date, rerun, then repeat the export check below. An earlier rerun reuses the same certificate.

### Turn signing on

Only the owner can write to `main`, and there is no second approval, so anyone who takes over that GitHub account can ship a build.

1. Freeze pushes, merges, dispatches and reruns on `main`, and drain active runs.
2. Confirm all eight `IOS_*` names are in the environment, and that no workflow on `main` reads the old repository secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` and `DEVELOPMENT_TEAM`. Then remove those four.
3. Confirm `TESTFLIGHT_GROUP` is unset, so nothing can reach external testers.
4. Set the repository variable `IOS_SIGNING_ENABLED` to `true`. Run TestFlight on `main` with `upload` and `testers` both **off**; `upload` defaults to on.
5. If the run passes, lift the freeze. Uploads are then ready to start by hand. If it fails, unset the variable first.

Setup proves development signing only. The export run in step 4 is the first proof that the key can sign for distribution. Processing and availability to testers show only in App Store Connect.

## Add testers

In the app's TestFlight tab, fill in Test Information, then add testers:

- **People on the team:** an internal group with automatic distribution gets every build.
- **Anyone else:** make an external group, and invite people by email or turn on its public link. Then set the repository variable `TESTFLIGHT_GROUP` to the group's name:

  ```bash
  gh variable set TESTFLIGHT_GROUP --body <name>
  ```

## Send a build to the external group

Send the first build by hand. The same command sends the latest `main` at any later time:

```bash
gh workflow run testflight.yml -f testers=true
```

After that first build, an upload also sends the group the first build of each new version, even with `testers` off. To start a version, bump `MARKETING_VERSION` in `apple/project.yml` and regenerate the project.

Each build for the group goes to beta review. Review takes about a day for a version's first build and is usually immediate after that. The build's What to Test lists the commits since the last build the group got, which a `testflight/<version>-<build>` tag on `main` marks.

## Stop uploads

Unset `IOS_SIGNING_ENABLED`, stop pending runs, and disable access to the environment. Cancel or drain active runs, then check existing builds in App Store Connect before retrying an interrupted delivery. Restore only a reviewed protected workflow, never broad secrets or unchecked uploads.

## How a build is signed

1. Xcode archives Release offline with development signing and development APS.
2. Xcode exports one App Store IPA with automatic cloud signing. Provisioning updates are allowed only at this step.
3. The workflow checks the signature, profile, ID, and groups of both bundles, and that the app has production APS.
4. [Xcode's `altool`](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) uploads that same IPA with the team API key.

The workflow publishes no signing files.
