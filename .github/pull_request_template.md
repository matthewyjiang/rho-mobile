<!-- What was wrong or missing, and what this PR does about it. -->

## What changed

-

## Tests

<!-- New or changed tests: the failure each one catches, and the layer that owns it (rho-ui-core, rho-mobile-core, or the app's XCTest). What you ran, what you checked by hand, and what you didn't check. A screen that changes: its screenshots, light and dark, at the default and an accessibility text size. -->

-

## Thermos

<!-- The combined review's verdict, each lens and the model it ran on, any fallback, and what was fixed or left. -->

-

## Checklist

- [ ] README and AGENTS.md describe the change
- [ ] `scripts/track-rho-ui.sh` not run, unless this needs a newer rho-ui (the Track rho-ui workflow moves the lock)
- [ ] The app's XCTest run (`scripts/build-xcframework.sh --test-support`, then `xcodebuild test`), when the app sees the change
