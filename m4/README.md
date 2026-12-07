# M4 shots: pairing and machines

Shot with `scripts/shoot-mockups.sh` in the iOS 26.5 Simulator on an iPhone 17, each state light and dark, at the default text size and AX2 (`-ax`). Images only, not for merging.

- `sheet-01-pair.png`: the pairing sheet.
  - `01-pair-empty`, `01-pair-pasted`: unchanged, except the placeholder now reads `rho_pair_…`, for version-1 and version-2 strings alike.
  - `01-pair-pairing` (new): pairing; the spinner takes the place of Pair, and the field and the paste button are disabled.
  - `01-pair-used`, `01-pair-expired`: the bridge's refusals, as before.
  - `01-pair-unreachable` (new): the bridge couldn't be reached, in rho-ui-core's words.
  - `01-pair-not-kept` (new): the code paired, but the Keychain or the machines file refused to keep it, in the OS's words.
- `sheet-02-machines.png`: machines.
  - `02-machines`, `02-machine`: the mockups' machines, which still offer Devices; the live app's don't yet (B2).
  - `02-machines-states`: every connection state; new at the end, below the fold: a machine whose token the Keychain no longer has ("No token for this machine. Pair again.").
  - `02-machine-refused`: a refused token.
