# MUFC 3.0.0: A1 look, glass timeline back, new MUFC logo

3.0.0 is MUFC 2.3.0 plus its active signed hotfix (2.3.0-10), with a new look. Business logic is unchanged.

## What changes

- **Flight Control dashboard.** The "Operations Overview" grid of square cards (2.1.10's `desktop-glass-v2`) is no longer loaded, so the original glass buttons on a timeline are back. `desktop-a1.js` lays them out: the bottom row on one luminous rail, MEAL ORDER above GD CHECK, INF TKT between FSC and NEXTDAY INFO, TKT above NET. Hidden cards (NBRD, INITIAL FLIGHT, BDT CHG, …) close up automatically when they appear or disappear. Each card sits in the supplied A1 glass frame, coloured by status (green done or waiting, yellow issue, red error), with a mirror reflection under the bottom row. Card frames have no corner highlight or line under the LED. All timeline, WARNING and Telex icons are redrawn in the iOS app style (24-unit white 2px lines). Google sign-in is hidden; email and password only. The WARNING button sits on the right between the Telex card and the timeline. Cards keep a fixed size like the old timeline: centred when they fit, otherwise the row can be dragged left and right with the mouse.
- **Cards** follow the supplied A1 SVGs (`MUFC-A1-Glass-Card`, `MUFC-A1-Timeline-Node`, `MUFC-A1-Glass-Timeline`): teal glass, light rim, mint underglow, mint check when done, mint number for counts (CHD LIST, NBRD, …) and smaller times for CCL / CC / INITIAL FLIGHT, amber for issues, dotted ring while pending.
- **Background** everywhere the Shanghai photo was: the supplied lake/light-wave image (`web/assets/a1/lake-background.webp`). Hotfix sequence 15 replaces that file with the blue cloud picture, which the web Flights page also uses.
- **Login** and **Select Your Flight** follow the supplied mock-ups: glass login card with the MUFC wordmark; flight card with number, spaced date, GATE / BDT / ETD and a glowing Enter Dashboard button. The REPORT / DA / NOTES / LBS buttons under it are hidden (they are in the top bar).
- **Logo.** Window bar and top bars show the current MUFC wordmark (white version of `has/public/assets/mufc-logo-v1.png`). Window, taskbar, `MUFC.exe` and installer icon use the current MUFC app icon (same as the iOS app).
- **Version** 3.0.0 (package.json and MUFC.exe file/product version). The client reads its own update feed, `/desktop-updates/stable/3.0.0/`.

All styles live in `web/desktop-a1.css`, loaded last on every page by `src/desktop-html.js`, so removing that one line returns the old look.

## Building

```
node scripts/prepare-desktop-3.0.0.cjs "C:\Program Files\MUFC" <new output dir> 3.0.0 <path to @electron/asar> "%APPDATA%\MUFC\updates\2.3.0\releases\2.3.0-10-cbs-preferred-names" <path to rcedit>
```

The base must be an installed 2.3.0. The hotfix files are checked against the SHA-256 in that release's signed receipt before they are copied. The script asserts every 2.3.0 text it replaces and that only the expected files change; it writes `release-app` and `verification.json`. `release-app\MUFC.exe --smoke-test` starts it with a throwaway profile and saves screenshots to `verification\`.

Build the installer with electron-builder `--prepackaged release-app` (appId `net.mufcapp.desktop`, NSIS guid `5a6c7831-3468-5ffd-9b41-c0363ea00568`, per-machine). No Windows code signing.

## Update trust from 3.0.0

The 2.3.0 signing material (Windows certificate `0CD6CA05…` and Ed25519 keys up to `mufc-lax-20261210`) is not on the current release computer, so 2.3.0 clients cannot be offered 3.0.0 automatically: **each computer installs 3.0.0 by hand once**. From 3.0.0 on:

- `update-config.json` trusts one Ed25519 key, `mufc-lax-20261221` (public half in `scripts/desktop-3.0.0/release-key-20261221.pub.pem`). The private key is on the release computer in `Documents\MUFC-Release-Key-20261221\hotfix-private.pem`; keep an offline backup — losing it means another manual install round.
- No Windows certificate pin. A Core installer is accepted when its SHA-256 matches the Ed25519-signed manifest, checked before MUFC closes and again by the helper right before it runs the EXE.
- `relax-update-limits.cjs` is applied: manifests may stay valid 93 days, hotfix health check 90 s per page / 5 min total, three tries before a release is blocked.
- Publish with `node scripts/desktop-updates/publish.cjs PLAN hotfix-private.pem OUTPUT` (`keyId` `mufc-lax-20261221`, `coreVersion` `3.0.0`, `bundledRoot` = `app-source/web`), upload to `/desktop-updates/stable/3.0.0/` (files first, then `manifest.json`). Renew the manifest before it expires.

## Hotfixes (3.0.0)

Every hotfix is applied to the bundled 3.0.0 web files, so `scripts/desktop-3.0.0/hotfix.cjs` keeps the edits of all earlier ones. A new Core version must include them too.

| Sequence | ID | Signed | Manifest expires | Uploaded | Changes |
| --- | --- | --- | --- | --- | --- |
| 2 | `3.0.0-1-flight-card-standby-columns` | 2026-12-21 | 2027-03-24 | 2026-12-21 22:32 UTC | Select Your Flight: "Arrival Time Record" and "Gate Lead Control Sheet" buttons removed (`flights.html` no longer loads `flight-briefing.js`). Forms, STANDBY LIST: Name 35 %, Ticket number 25 %, Class 8 %, Time 9 %, Remarks the rest; still one A4 page. |
| 3 | `3.0.0-2-glass-header` | 2026-12-22 | 2027-03-25 | 2026-12-22 00:51 UTC | Flight Control header: the GATE / BDT / ETD rings become the supplied "K" glass header (`a1-glass-header.css` and `.svg`, loaded by `index.html`, live text on top). The flight number no longer stays invisible when MUFC opens behind another window. WARNING sits further right; in short windows the background wave stays below the header. Includes everything in sequence 2. |
| 4 | `3.0.0-3-header-arc` | 2026-12-22 | 2027-03-25 | 2026-12-22 00:58 UTC | Header redrawn after the desktop mock-up: the light arc starts flat at the left, rises over the GATE lens with a gap and ends above the Telex card; straight base line, no divider, BDT / ETD left-aligned. Includes sequence 3. |
| 5 | `3.0.0-4-sapphire-gate` | 2026-12-22 | 2027-03-25 | 2026-12-22 01:49 UTC | GATE lens replaced by the supplied `MUFC-Gate-Sapphire-Glass-V2`; the arc stays as in sequence 4. Includes sequence 4. |
| 6 | `3.0.0-5-app-gate` | 2026-12-22 | 2027-03-25 | 2026-12-22 01:53 UTC | GATE lens is the iOS app's one (owner's choice), in place of the V2 lens; arc unchanged. Includes sequence 5. |
| 7 | `3.0.0-6-wch` | 2026-12-22 | 2027-03-25 | 2026-12-22 02:16 UTC | Timeline: a permanent WCH card, fourth above the rail, between CHD LIST and GOV/AQQ. It counts passengers with a boarding number and WCHR, WCHS or WCHC, like the iOS app's tile, and opens the counts and the list; passengers without a boarding number are listed separately. Includes sequence 6. |
| 8 | `3.0.0-7-app-icons` | 2026-12-22 | 2027-03-25 | 2026-12-22 02:19 UTC | Timeline icons look like the iOS app's Flight Control tiles (`a1-app-icons.js`). They are drawn for MUFC: Apple's SF Symbols may not be used on Windows. Includes sequence 7. |
| 9 | `3.0.0-8-fedex-invoice` | 2026-12-24 | 2027-03-27 | 2026-12-24, about 03:34 UTC | LBS Shipment, FedEx: Invoice # and Price instead of BDO, with a form to update them on a saved shipment (`cbs.html`). Needs the server with `type: shipping_invoice`. Includes sequence 8. |
| 10 | `3.0.0-9-missing-bag-columns` | 2026-12-24 | 2027-03-27 | 2026-12-24, 17:12 UTC | LBS Missing Bag Report without the Airline and Source columns (`cbs.html`). Includes sequence 9. |
| 11 | `3.0.0-10-lbs-settings-button` | 2026-12-24 | 2027-03-27 | 2026-12-24, 20:22 UTC | LBS sidebar: the client's Settings button looks like Form / Refresh / Logout and is only its icon when the sidebar is folded (`cbs.html`). Includes sequence 10. |
| 12 | `3.0.0-11-lbs-comment-width` | 2026-12-24 | 2027-03-27 | 2026-12-24, 20:24 UTC | LBS Case Activity: comments of one or two days fill the card; three or more days look as before (`cbs.html`). Includes sequence 11. |
| 13 | `3.0.0-12-lbs-sidebar-avatar` | 2026-12-24 | 2027-03-27 | 2026-12-24, 20:31 UTC | LBS folded sidebar: the circle on top shows the signed-in person's profile photo (first letter of the name without one) and is centred (`cbs.html`). Includes sequence 12. |
| 14 | `3.0.0-13-lbs-final-destination` | 2026-12-24 | 2027-03-27 | 2026-12-24, 23:15 UTC | LBS Current Stage: "Final Destination make Report" emails the passenger to file the report at the final destination, then closes the case (`cbs.html`). Needs the server with `type: final_destination`. Includes sequence 13. |
| 15 | `3.0.0-14-cloud-background` | 2026-12-26 | 2027-03-29 | 2026-12-26, 06:12 UTC | Blue cloud picture instead of the lake on the login, Select Your Flight and Flight Control pages (`assets/a1/lake-background.webp` replaced). WARNING sits below the Telex card, further left (`a1-glass-header.css`). Includes sequence 14. |
| 16 | `3.0.0-15-one-row-timeline` | 2026-12-26 | 2027-03-29 | 2026-12-26, 06:17 UTC | Timeline: MEAL ORDER, INF TKT, TKT and WCH move down into the bottom row, so all cards stand in one row at their usual size; when they do not fit the window the row scrolls and can be dragged (`index.html`, `a1-glass-header.css`). Includes sequence 15. |
| 17 | `3.0.0-16-sapphire-login` | 2026-12-26 | 2027-03-29 | 2026-12-26, 06:27 UTC | Login: the supplied MUFC-Sapphire-Login-Panel (navy glass, light-blue rim) replaces the teal card; logo waves, fields and the Login button turn blue (`a1-sapphire-login.css`, `a1-sapphire-login.svg`, linked in `login.html`). Includes sequence 16. |
| 18 | `3.0.0-17-sapphire-flight` | 2026-12-26 | 2027-03-29 | 2026-12-26, 06:30 UTC | Select Your Flight: the flight card uses the sapphire glass panel of the login and a blue Enter Dashboard button (`a1-sapphire-flight.css`, linked in `flights.html`). Includes sequence 17. |
| 19 | `3.0.0-18-sapphire-buttons` | 2026-12-26 | 2027-03-29 | 2026-12-26, 06:32 UTC | Login and Enter Dashboard buttons in sapphire glass: deep sapphire body, glossy upper half, light-blue rim and soft glow (`a1-sapphire-button.css`, linked in `login.html` and `flights.html`). Includes sequence 18. |
| 20 | `3.0.0-19-settings-icon` | 2026-12-26 | 2027-03-29 | 2026-12-26, 06:37 UTC | Settings button is a three-slider icon on a small sapphire glass button on every page (`a1-settings-icon.css`, linked at the end of each page but `cbs.html` and `reports.html`); the LBS sidebar keeps its label with the same icon. Includes sequence 19. |
| 21 | `3.0.0-20-settings-icon-centre` | 2026-12-26 | 2027-03-29 | 2026-12-26, 06:47 UTC | Settings icon centred on a fixed 40×38 button: the pages' own `.flight-topbar #mufc-settings-button` rules had made it wide and transparent (`a1-settings-icon.css`, doubled id, icon as the button's background). Includes sequence 21. |
| 22 | `3.0.0-21-missing-bag-buttons` | 2026-12-26 | 2027-03-29 | 2026-12-26, 07:06 UTC | LBS Missing Bag Report: Create Rush and Acknowledge side by side on the right of an Open row instead of one above the other (`cbs.html`). Includes sequence 21. |
| 23 | `3.0.0-22-lbs-chat` | 2026-12-27 | 2027-03-30 | 2026-12-27, 07:06 UTC | LBS case: comments as a chat with an input box under it (own on the right in green, Enter sends), pictures in the chat and in Records, and the case updates behind + in place of Current Stage and Resolution. Emails is the second tab. Delivery Information is its own card with Edit, under Passenger information (`cbs.html`, `lbs-chat.js`, `lbs-chat.css`). Needs the server with `type: delivery`. Case Progress is unchanged. Includes sequence 22. |
| 24 | `3.0.0-23-lbs-comments-icon` | 2026-12-27 | 2027-03-30 | 2026-12-27, 07:22 UTC | LBS case: the Comments tab shows two speech bubbles instead of the word, in the tab colours; the word stays as tooltip and for screen readers (`lbs-chat.js`, `lbs-chat.css`). Includes sequence 23. |
| 25 | `3.0.0-24-lbs-chat-height` | 2026-12-27 | 2027-03-30 | 2026-12-27, 07:22 UTC | LBS case: the chat's messages take 61 % of the window height instead of 46 %, and 38 % while the panel behind + is open (`lbs-chat.css`). Includes sequence 24. |
| 26 | `3.0.0-25-lbs-chat-vector` | 2026-12-27 | 2027-03-30 | 2026-12-27, 07:28 UTC | LBS case: the Comments tab icon is the supplied vector HAS-Aviation-Chat (two bubbles, a wing cut out of the front one) in the same tab colours (`lbs-chat.js`, `lbs-chat.css`). Includes sequence 25. |
| 27 | `3.0.0-26-lbs-record-photos` | 2026-12-27 | 2027-03-30 | 2026-12-27, 07:44 UTC | LBS case: a picture sent in the chat shows only in the chat; Records has its own Add photo button and shows only pictures added there (`lbs-chat.js`, `lbs-chat.css`). Needs the server with `place` in `cbsCasePhotos.js`. Includes sequence 26. |
| 28 | `3.0.0-27-not-done-red` | 2026-12-27 | 2027-03-30 | 2026-12-27, 07:54 UTC | Flight Control timeline: a card that is not done yet is red instead of grey; done stays green, a found problem yellow. Grey is left for no flight data yet and NEXTDAY INFO being sent (`index.html`, `a1-glass-header.css`). Includes sequence 27. |
| 29 | `3.0.0-28-lbs-chat-blue` | 2026-12-27 | 2027-03-30 | 2026-12-27, 22:06 UTC | LBS case chat: own messages are white on blue instead of dark on green (`lbs-chat.css`). Includes sequence 28. |
| 30 | `3.0.0-29-warning-click` | 2026-12-28 | 2027-03-31 | 2026-12-28, 02:54 UTC | Flight Control: WARNING can be clicked anywhere on the button and its ring. In windows up to about 900 px high the empty space above the timeline lay over it and took the clicks (`a1-glass-header.css`). Includes sequence 29. |
| 31 | `3.0.0-30-new-logo` | 2026-12-28 | 2027-03-31 | 2026-12-28, 03:01 UTC | New MUFC wordmark (white letters, one cyan arc) in the window bar, the top bars and the login card (`assets/a1/mufc-logo-light.png` replaced, colour filter removed from `a1-sapphire-login.css`). The desktop, taskbar and installer icon (`assets/MUFC.png`, `MUFC.ico`) only change with a new Core installer. Includes sequence 30. |
| 32 | `3.0.0-31-warning-glass` | 2026-12-28 | 2027-03-31 | 2026-12-28, 03:04 UTC | Flight Control: WARNING is the supplied red glass button (`a1-warning-glass.svg`) with the live count; the turning ring and sweep are gone. Same place, and still clickable everywhere (`a1-glass-header.css`). Includes sequence 31. |
| 33 | `3.0.0-32-lbs-chat-grid` | 2026-12-28 | 2027-03-31 | 2026-12-28, 23:23 UTC | LBS case: the + of the chat moves to the right of the tabs as the app's four squares, a cross while it is open; its panel opens under the tabs, on both of them (`lbs-chat.js`, `lbs-chat.css`). Includes sequence 32. |
| 34 | `3.0.0-33-lbs-chat-live` | 2026-12-29 | 2027-04-01 | 2026-12-29, 02:22 UTC | LBS case: comments and pictures of others appear in the chat by themselves, also while someone writes or has the panel open; the page refreshes with the cursor in an empty comment box, and a lost live connection is opened again (`lbs-chat.js`, `cbs-chat.cjs`). Includes sequence 33. |
| 35 | `3.0.0-34-mu-photo` | 2026-12-29 | 2027-04-01 | 2026-12-29, 04:49 UTC | Profile for @mu.com logins: PROFILE in the account menu opens a page with only their photo, to change or remove (`mu-photo.cjs`). Needs the server's `/profile-api` with `account`. Includes sequence 34. |
| 36 | `3.0.0-35-boarding-panel` | not yet | | | Flight Control: a Boarding panel between the header and the timeline with the live boarding numbers of m-board, without infants (`a1-boarding.js`, `a1-boarding.css`). Shown only once there is a number. Fifteen in a row in scan order, so a full row never changes; the button at the end of a row copies `bab:041,052,…`. A click works on its row only: the number and those before it turn green, those after it red; on the last green number the whole row turns red. It is saved as m-board's own mark. The light before the title breathes green while live and is grey when the connection is lost. Uses the server's existing `/cbs-scan` endpoints. All rows show at once, nothing scrolls: one column, and with more rows they get lower and the numbers smaller; up to 880 px high the timeline stands 60 to 80 px lower for it. WARNING stands to the right of the Boarding rows, halfway between the Telex card and the rail, a little smaller in windows up to 800 px high (`a1-glass-header.css`). Includes sequence 35. |

Sequence 1 was only signed locally as a test and never uploaded; the next one is 36. On Windows check the sources out with LF (`core.autocrlf=false`): with CRLF the hashes of unchanged files differ. New files are in `scripts/desktop-3.0.0/hotfix/`. Clients refuse a hotfix that contains a file named `desktop-*`, `flight-session.js` or `assets/firebase/*`, so `desktop-a1.css` cannot be changed by one: style changes go in a new file that the page loads.

Next hotfix: extract the installed 3.0.0 `resources/app.asar`, add the edit to `hotfix.cjs` and give it a new `ID`, then

```
node scripts/desktop-3.0.0/hotfix.cjs <app-source>/web <new output dir>
node scripts/desktop-updates/publish.cjs PLAN "%USERPROFILE%\Documents\MUFC-Release-Key-20261221\hotfix-private.pem" <feed dir>
```

with `hotfix: {id, root: <output dir>/web, files}` as printed by `hotfix.cjs`. Clients check at startup and every 15 minutes, and switch only on the login or flight-selection page after 30 idle seconds.

## Core 3.1

`scripts/prepare-desktop-3.1.cjs` turns the app folder of 3.0.0 into 3.1.8: every page change of `hotfix.cjs` up to `3.0.0-35-boarding-panel`, the MUFC icon of 2026-12-28 for the program, taskbar and Setup, and the server's `flightContext.js` and `syParser.js` (passengers under a wrong boarding number, PR 2184), which are Core files that no hotfix can change. It also has the 3.1.4 hotfixes up to sequence 5 (below). Given the app folder of an earlier 3.1 instead, it changes only those pages, the Core edits that version does not have yet, the version and the feed.

```
npm install --prefix <tools> @electron/asar rcedit electron-builder
node scripts/prepare-desktop-3.1.cjs "C:\Program Files\MUFC" <new output dir> <tools>\node_modules\@electron\asar\lib\asar.js <tools>\node_modules\rcedit\lib\index.js
<output dir>\release-app\MUFC.exe --smoke-test
node <tools>\node_modules\electron-builder\cli.js --prepackaged <output dir>\release-app --projectDir <output dir>\app-source --config <output dir>\electron-builder.json --win nsis --x64
```

Setup replaces the installed MUFC (same NSIS guid) and is not signed for Windows, so SmartScreen may warn. Built 2026-12-30: `MUFC-Setup-3.1.4.exe`, 201,849,368 bytes, SHA-256 `fcfc902f67c171facd3241f78fa38efc1509d4b3a5624f8b240c0b66a3e7176b`; it replaces the earlier 3.1 Setups of the same day. Each version reads its own feed, such as `/desktop-updates/stable/3.1.4/`; until a manifest is uploaded there it finds no updates, and 3.0.0 hotfixes do not reach it. The next hotfix for 3.1.4 starts from its own pages, not from `hotfix.cjs`.

3.1.6 (`scripts/desktop-3.0.0/core-folders.cjs`): Settings has a Clear button for each folder, and a folder with more than 64 MB of logs is refused before anything is read (a day has about 5 MB). With a whole Google Drive chosen, 1 GB, 3.1.5 and older read all of it again every 10 seconds and fail with "Invalid string length"; with about 280 MB the window stood still for 19 s at a time. Flight tracking is then off, as without a folder. Built 2026-12-31: `MUFC-Setup-3.1.6.exe`, 202,008,002 bytes, SHA-256 `94914399c38015e05bdd81c8c5fb21eba33aefa41eb33b4531dadd7c6c02bbd9`; it has the same pages as 3.1.4 with sequence 5.

3.1.5 (`MUFC-Setup-3.1.5.exe`, built 2026-12-31, 202,006,313 bytes, SHA-256 `05628a6c7b805506e3ac0920ddf6eeac9f8308f291b168dcd7b5206079f7aacb`) has the same pages as 3.1.4 with sequence 4. Computers with 3.1.4 stay on 3.1.4 and its feed, so every hotfix is published for each version in use: for `coreVersion` `3.1.4` (next sequence 7, all earlier files included), `3.1.6` (next sequence 2) and `3.1.5` (next sequence 1), each with everything that changed since that Setup.

3.1.7 (`scripts/desktop-3.0.0/core-seats.cjs`): Seat Change. A button left of Settings on Flight Control shows how many requests wait (`a1-seats.js`) and opens them in a window of their own (`seat-requests.html`, `.css`, `.js`): Requests approves or rejects, Seat Control opens and closes the seats of the flight, Records lists every request by day with who asked and who decided (also behind S-REQ, left of FORM). MUFC opens its own pages only in the main window, so the second window is a Core file (`src/seat-window.cjs`, with `src/seat-preload.js`) and no hotfix can bring it; the pages themselves can be changed by one later. The window asks the main window for the sign-in and closes on sign-out. Needs the server with `seatRequests.js` first. It also has the 3.1.6 hotfixes up to sequence 2. Check with the real Electron (`npm i electron@44.5.1` in a folder outside the repo): `node test/desktopSeats.electron.cjs <3.1.9 app source> <electron program> [screenshot folder]`, under `xvfb-run` on Linux.

Built 2027-01-02: `MUFC-Setup-3.1.7.exe`, 202,019,637 bytes, SHA-256 `94535a78282d6b1bcbae6ec55daa9c1761f8805c7d6206a59c5621c82668dfe1`.

3.1.8: the Seat Change button and window are called Seat Request, and the window stays in front of all others, eTerm included (`alwaysOnTop` in `src/seat-window.cjs`, a Core file). Everything else is 3.1.7. The app is renamed in the same way. Built 2027-01-02: `MUFC-Setup-3.1.8.exe`, 202,019,342 bytes, SHA-256 `3d4f04d238033b5ea7281d364bd0751a8d2cd68f80cc85e253b5f722119d8423`.

3.1.9: Offer. Flight Control offers another seat than the one asked for, the agent accepts or declines in the app, and the answer is in Records. Approve gives only the requested seat; a request in words can be approved with any seat. Seat Control has three marks to drag onto a seat or a row number: Crew seat, Locked and Broken; a marked seat is closed and can be neither requested nor given. Seat Control also shows the seat map that eTerm last printed (`SE`, read by `core/seat-map.js` from the logs): checked in, pre-assigned, locked and open. Locked seats can be requested; a red X closes a seat. Marks lie over eTerm. The main window (`a1-seats.js`) sends the taken and locked seats to the server, and the app refuses the taken ones. Needs the server of PR 2220 first. Built 2027-01-02: `MUFC-Setup-3.1.9.exe`, 202,026,562 bytes, SHA-256 `04d47d5a524074b634c324f01bd8ed4e258dbc97523b4e943fd2f3c7713ad5da`.

### Hotfixes (3.1.4)

The changed files come straight from `scripts/desktop-3.0.0/hotfix/`: `hotfix.root` is a folder with only those files, `bundledRoot` the `web` folder of the 3.1.4 app source, `coreVersion` `3.1.4`, and the feed folder `/desktop-updates/stable/3.1.4/`. Each hotfix must contain the files of all earlier ones, and the next Core version too (add files to `PANEL` and page edits to `PAGES` in `prepare-desktop-3.1.cjs`).

| Sequence | ID | Uploaded | Manifest expires | Change |
| --- | --- | --- | --- | --- |
| 1 | `3.1.4-1-warning-position` | 2026-12-30, 20:28 UTC | 2027-04-02 | WARNING at the right edge, halfway between the Telex card and the timeline (`a1-boarding.js`, `a1-boarding.css`, `a1-glass-header.css`). |
| 2 | `3.1.4-2-warning-position` | 2026-12-30, 20:30 UTC | 2027-04-02 | WARNING further left, to the right of the Boarding rows. Same files; replaces sequence 1. |
| 3 | `3.1.4-3-lbs-case-types` | 2026-12-30, 21:09 UTC | 2027-04-02 | LBS Open and Closed Case: AHL, DPR, OHL and Unload Bag buttons; closed cases by closing time, newest first (`cbs.html`). Includes sequence 2. The next is 4. |
| 4 | `3.1.4-4-tracking-off` | 2026-12-31, 01:16 UTC | 2027-04-03 | Flight Control without an eTerm log folder, or with one that cannot be opened: the header, Telex Checklist, WARNING and timeline are hidden and the page stops reading flight data; Boarding stays, and a line with "Choose folder" says why. It comes back by itself (`index.html`, `a1-tracking.js`, `a1-tracking.css`, `a1-boarding.js`). Includes sequence 3. |
| 5 | `3.1.4-5-folder-too-large` | 2026-12-31, 01:29 UTC | 2027-04-03 | A log folder that is far too large (a whole Google Drive) also turns flight tracking off, with a line that says so (`a1-tracking.js`). The Core of 3.1.4 can still read that folder again in the background; 3.1.6 does not. Includes sequence 4. |
| 6 | `3.1.4-6-boarding-sign-in` | 2027-01-02, 00:55 UTC | 2027-04-05 | Boarding: a click is also saved in the minutes when the client's stored sign-in has run out (55 minutes) and is not renewed yet (about 60); before, it said "not saved" (`a1-boarding.js`). Includes sequence 5. For 3.1.6 the same file is sequence 1 of its own feed, `3.1.6-1-boarding-sign-in`, uploaded at the same time. The next are 7 for 3.1.4 and 2 for 3.1.6. |
| 7 | `3.1.4-7-sign-in-renewal` | 2027-01-02, 01:07 UTC | | Flight Control renews the sign-in when it is 45 minutes old, so the client's stored one (55 minutes) no longer runs out while that page is open: email checks, flight sync and live data stopped for about 5 minutes an hour (`a1-boarding.js`). Includes sequence 6. For 3.1.6 it is sequence 2, `3.1.6-2-sign-in-renewal`. |

3.1.9 has its own feed. Sequence 1 (after the server update of PR 2221): several seats in one request (`31DFGH`), no Sale seats (every seat that can be requested is a yellow lock), and Set crew default, which makes the crew seats of this flight those of every flight (`seat-requests.html`, `.css`, `.js`); uploaded 2027-01-02, 04:58 UTC, expires 2027-04-05. Sequence 2: a seat given to a passenger is shown as a person, like one that is checked in (`seat-requests.js`, sequence 1 included). The next is 3.

From sequence 3 on, `cbs.html` is in the hotfix too: it is not a file in the repo but the 3.1.4 page with the edits of `cbs-case-types.cjs`, written by `node scripts/desktop-3.0.0/hotfix/cbs-case-types.cjs <3.1.4 web folder> <hotfix.root>`. The next Core version must apply the same edits. Check: `node test/desktopCaseTypes.browser.cjs <3.1.4 web folder>`.

From sequence 4 on the same goes for `index.html`: `node scripts/desktop-3.0.0/hotfix/flight-tracking.cjs <3.1.4 web folder> <hotfix.root>`. Check: `node test/desktopTracking.browser.cjs <3.1.4 web folder>`.
