# TestFlight releases

The TestFlight workflow (`.github/workflows/testflight.yml`) builds the app and uploads it for testers.

| Run | Result |
| --- | --- |
| Pull request | An unsigned archive, with no signing secrets or deployment environment |
| Push to protected `main` | An upload for internal testers |
| Manual run on `main` | An upload for internal testers, and for the external group with `testers` on |
| Manual run on `main` with `upload` and `testers` both off | A signed and checked export, with no upload |

Uploads happen only on the upstream repository, only from `main`, and only while the repository variable `IOS_SIGNING_ENABLED` is `true`. The run number and attempt give the build number, such as `12.1`. The commit subject gives What to Test.

## Set up signing

1. Enforce reviewed changes to `main`, including workflows, without bypass. GitHub's `ref_protected` flag alone only indicates that a rule applies.
2. Restrict the `ios-signing` environment to the `main` branch: no pull request refs, tags, other branches, or extra deployment approval. The archive and tester jobs both use this environment.
3. Use disposable hosted runners. The archive runner needs an `altool` with `--api-key`, `--api-issuer`, and `--wait`.
4. Set these secrets in the `ios-signing` environment only, never at repository or organization scope:

   | Secret | Value |
   | --- | --- |
   | `IOS_ASC_KEY_ID`, `IOS_ASC_ISSUER_ID`, `IOS_ASC_KEY_P8` | App Store Connect team key with cloud signing and tester access; `.p8` text or base64 |
   | `IOS_DEVELOPMENT_TEAM` | Team ID matching both App ID prefixes |
   | `IOS_DEVELOPMENT_P12_BASE64`, `IOS_DEVELOPMENT_P12_PASSWORD` | Single-line base64 of a reusable Apple Development identity with private key, and its password |
   | `IOS_APP_PROFILE_BASE64`, `IOS_NSE_PROFILE_BASE64` | Single-line base64 of Xcode-managed iOS development profiles for `com.matthewyjiang.rho` and `com.matthewyjiang.rho.notifications` respectively |

5. Check that both profiles cover that identity, a registered device, and each target's default and shared Keychain groups. The app's profile needs push.
6. Confirm that matching distribution provisioning exists.

## Turn on uploads

Before you merge the protected workflow, confirm the protections above, stage the environment, and set `IOS_SIGNING_ENABLED` to `true`. Then coordinate a window in which only trusted writers have access:

1. Drain existing releases.
2. Immediately before merging, remove the old repository or organization `ASC_*` and `DEVELOPMENT_TEAM` secrets. Until you remove them, workflows in the same repository could read them.
3. Merge, and allow no other `main` pushes in between.

The merge push runs the first protected upload. A failed check stops delivery.

## Stop uploads

Unset `IOS_SIGNING_ENABLED`, stop pending runs, and disable access to the environment. Check App Store Connect before you retry an interrupted delivery. Restore only a reviewed protected workflow, never broad secrets or unchecked uploads.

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

After that first build, `main` also sends the group the first build of each new version. To start a version, bump `MARKETING_VERSION` in `apple/project.yml` and regenerate the project.

Each build for the group goes to beta review. Review takes about a day for a version's first build and is usually immediate after that. The build's What to Test lists the commits since the last build the group got, which a `testflight/<version>-<build>` tag on `main` marks.

## How a build is signed

1. Xcode archives Release offline with development signing and development APS.
2. Xcode exports one App Store IPA with automatic cloud signing. Provisioning updates are allowed only at this step.
3. The workflow checks the signature, profile, ID, and groups of both bundles, and that the app has production APS.
4. [Xcode's `altool`](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) uploads that same IPA with the team API key.

The workflow publishes no signing files.
