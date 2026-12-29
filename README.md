# Updates for Elpris-skærm

The displays look here once a day for a newer version of their firmware, each in its own folder:

| Display | Address |
|---|---|
| reTerminal E1002, version 1.0.13 or older | `https://skaerm.rvso.dev/` |
| reTerminal E1002, newer versions | `https://skaerm.rvso.dev/e1002/` |
| reTerminal E1003 (none released yet) | `https://skaerm.rvso.dev/e1003/` |

The files at the top are the same as in `e1002/`. The last ones must stay there: a display that has been switched off for long
finds its way through them.

- `update.txt`, the `.bin` files and the source zips are written by `scripts/release.ps1` in the project itself. There are
  none until the first release.
- Every firmware file is signed. A display installs only what is signed with a key it knows, and never an older version, so
  a changed or foreign file here is refused.
- The files hold no names, places, calendar links or passwords. Those are entered on each display and stay there.

## Source and licences

The firmware is free software under the GNU GPL version 3. The source of version `x.y.z` is
`elpris-skaerm-x.y.z-source.zip`, beside `elpris-skaerm-x.y.z.bin`: unpack it and follow its `README.md` to build and
flash it yourself over USB. Displays only take updates over Wi-Fi that are signed with the owner's keys.

The zip holds the licence texts: `LICENSE` (GPLv3), `THIRD-PARTY.md` (ESPHome, ESP-IDF and the other parts of the
firmware) and `packages/fonts/OFL.txt`.

The firmware contains the typeface Inter, Copyright 2016 The Inter Project Authors, under the SIL Open Font License 1.1
(`OFL-Inter.txt`). Prices come from Strømligning and weather from Open-Meteo.
