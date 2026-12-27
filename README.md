# Updates for Elpris-skærm

The displays look here once a day for a newer version of their firmware.

- `update.txt` and the `.bin` files are written by `scripts/release.ps1` in the project itself. There are none until the
  first release.
- Every file is signed. A display installs only what is signed with a key it knows, and never an older version, so a
  changed or foreign file here is refused.
- The files hold no names, places, calendar links or passwords. Those are entered on each display and stay there.

The firmware contains the typeface Inter, Copyright 2016 The Inter Project Authors, under the SIL Open Font License 1.1
(`OFL-Inter.txt`). Prices come from Strømligning and weather from Open-Meteo.
