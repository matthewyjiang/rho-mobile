# TestFlight releases

Run TestFlight by hand from protected `main` in rho-mobile. A push, merge or pull request starts no TestFlight job. To sign and check an export **without uploading**:

```bash
gh workflow run testflight.yml -R matthewyjiang/rho-mobile --ref main \
  -f rho_ui_sha=a413dfc290612c800f0a57c9e5cbd08cc82c2c4d -f upload=false
```

Replace the example with the full SHA of the reviewed rho-ui commit. Ubuntu checks that signing is enabled and that the commit is the tip of rho-ui’s protected `main` or an ancestor. If GitHub cannot confirm either protection or history, no Mac starts. The Mac checks out the approved SHA, not the moving branch.

Set `upload=true` to upload for **internal testing only**. Use an internal TestFlight group with automatic distribution. There is no external delivery or SwiftUI build in this workflow.

Both bundles take `MARKETING_VERSION` from `phone/ios/Rho.xcodeproj` (0.2.0 at the example commit). This workflow overrides `CURRENT_PROJECT_VERSION` with its run number and attempt, continuing the sequence after 0.1.0 (286.1). Export preserves both numbers.

Review the source and its locked dependencies before dispatch. The Mac installs Rust from `phone/mise.toml`, runs `phone/ios/build.py` (including Cargo build scripts) and checks an unsigned archive before signing. The signing scripts come from a separate rho-mobile checkout. Only signing and distribution steps receive signing secrets, but steps share a runner: earlier code can affect later steps. rho-ui’s checker runs only on the unsigned archive. Xcode reads the rho-ui project again during offline signing. rho-mobile’s `scripts/check-archive.sh` checks the signed archive. Neither checkout retains Git credentials.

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
3. Set the repository variable `IOS_SIGNING_ENABLED` to `true`. Run the export check above.
4. If the run passes, lift the freeze. If it fails, unset the variable first.

Setup proves development signing only. The export check tests cloud signing. The run summary lists the development certificate and both profile expiry dates. Processing and availability to testers show only in App Store Connect.

## Stop uploads

Unset `IOS_SIGNING_ENABLED`, stop pending runs, and disable access to the environment. Cancel or drain active runs, then check existing builds in App Store Connect before retrying an interrupted delivery. Restore only a reviewed protected workflow, never broad secrets or unchecked uploads.

## How a build is signed

1. Xcode archives Release offline with development signing and development APS.
2. Xcode exports one App Store IPA with automatic cloud signing. Provisioning updates are allowed only at this step.
3. The workflow checks the signature, profile, ID, and groups of both bundles, and that the app has production APS.
4. Only with `upload=true`, [Xcode's `altool`](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) uploads that same IPA with the team API key.

The workflow publishes no signing files.
