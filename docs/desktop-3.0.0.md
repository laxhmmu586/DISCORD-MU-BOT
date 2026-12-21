# MUFC 3.0.0: A1 look, glass timeline back, new MUFC logo

3.0.0 is MUFC 2.3.0 plus its active signed hotfix (2.3.0-10), with a new look. Business logic is unchanged.

## What changes

- **Flight Control dashboard.** The "Operations Overview" grid of square cards (2.1.10's `desktop-glass-v2`) is no longer loaded, so the original glass buttons on a timeline are back. `desktop-a1.js` lays them out: the bottom row on one luminous rail, MEAL ORDER above GD CHECK, INF TKT between FSC and NEXTDAY INFO, TKT above NET. Hidden cards (NBRD, INITIAL FLIGHT, BDT CHG, …) close up automatically when they appear or disappear. Each card sits in the supplied A1 glass frame, coloured by status (green done or waiting, yellow issue, red error), with a mirror reflection under the bottom row. Card frames have no corner highlight or line under the LED. All timeline, WARNING and Telex icons are redrawn in the iOS app style (24-unit white 2px lines). Google sign-in is hidden; email and password only. The WARNING button sits on the right between the Telex card and the timeline. Cards keep a fixed size like the old timeline: centred when they fit, otherwise the row can be dragged left and right with the mouse.
- **Cards** follow the supplied A1 SVGs (`MUFC-A1-Glass-Card`, `MUFC-A1-Timeline-Node`, `MUFC-A1-Glass-Timeline`): teal glass, light rim, mint underglow, mint check when done, mint number for counts (CHD LIST, NBRD, …) and smaller times for CCL / CC / INITIAL FLIGHT, amber for issues, dotted ring while pending.
- **Background** everywhere the Shanghai photo was: the supplied lake/light-wave image (`web/assets/a1/lake-background.webp`).
- **Login** and **Select Your Flight** follow the supplied mock-ups: glass login card with the MUFC wordmark; flight card with number, spaced date, GATE / BDT / ETD and a glowing Enter Dashboard button. The REPORT / DA / NOTES / LBS buttons under it are hidden (they are in the top bar).
- **Logo.** Window bar and top bars show the current MUFC wordmark (white version of `has/public/assets/mufc-logo-v1.png`). Window, taskbar, `MUFC.exe` and installer icon use the current MUFC app icon (same as the iOS app).
- **Version** 3.0.0 (package.json and MUFC.exe file/product version). The client reads its own update feed, `/desktop-updates/stable/3.0.0/`.

All styles live in `web/desktop-a1.css`, loaded last on every page by `src/desktop-html.js`, so removing that one line returns the old look.

## Building

```
node scripts/prepare-desktop-3.0.0.cjs "C:\Program Files\MUFC" <new output dir> 3.0.0 <path to @electron/asar> "%APPDATA%\MUFC\updates\2.3.0\releases\2.3.0-10-cbs-preferred-names" <path to rcedit>
```

The base must be an installed 2.3.0. The hotfix files are checked against the SHA-256 in that release's signed receipt before they are copied. The script asserts every 2.3.0 text it replaces and that only the expected files change; it writes `release-app` and `verification.json`. `release-app\MUFC.exe --smoke-test` starts it with a throwaway profile and saves screenshots to `verification\`.

Then sign `release-app\MUFC.exe` and build the installer with the existing release steps (`sign-core.ps1`, electron-builder `--prepackaged`), and publish a signed 3.0.0 feed with `scripts/desktop-updates/publish.cjs` before 2.3.0 clients are offered the Core update.
