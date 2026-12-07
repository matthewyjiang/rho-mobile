# M4 shots: devices

Shot with `scripts/shoot-mockups.sh` in the iOS 26.5 Simulator on an iPhone 17, each state light and dark, at the default text size and AX2 (`-ax`). Images only, not for merging.

- `sheet-07-devices.png`: the device list and Revoke.
  - `07-devices`: each device with its platform, whether it is connected or when it was last seen, and when it paired; this device marked; Revoke on every row, this device's included. At AX2, "This device" and Revoke go under the name. `rho-ui` is a token from a rho before pairing dates: "Never connected", no paired date.
  - `07-devices-revoke`: Revoke asks first.
  - `07-devices-revoke-this` (new): revoking this device asks first and says the machine goes: "Revoke and Remove workstation".
- `sheet-07-devices-states.png` (new):
  - `07-devices-failed`: the daemon refused, here a rho before paired devices, in rho-ui-core's words.
  - `07-devices-old-rho`: a rho before 3.14 revokes in its own credential store, which may not be the bridge's, so a revoked device may still get in: said under the list for as long as that rho runs.
- `sheet-07-pair-device.png`: Pair a device.
  - `07-pair-device`: the QR code, the string, Share, Copy, and the countdown, live in the app.
  - `07-pair-device-expired` (new): the code expired; New Code mints another.
  - `07-pair-device-failed` (new): minting failed, here no bridge set up, in the daemon's words.
- `sheet-02-machine.png`: the machine screen, which offers Devices again in the live app.
