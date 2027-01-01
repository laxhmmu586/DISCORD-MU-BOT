# Arrival and Departure briefing

The standalone Departure employee view uses a read-only briefing sheet matching the camera photo: flight information, booking/specials/time checks beside Price, Details, Counter/Gate assignments, then Membership Information. Counter and Gate use buttons to switch between full-width panels; selection persists through live updates. Booking and Price stack on phones. Membership uses five category buttons in one row (Platinum, Gold, Silver, Elite+, Elite) with a benefit card and Business/Economy selection where applicable; selections persist through live updates. The reference dialog uses the same single-row category layout. Special Information uses expanding text cards to keep labels and long values inside their frames. Membership includes every tier/cabin and uses the same saved reference values and English-label normalization as the existing editor. Camera PNGs include both assignment groups and the complete Membership table.

Membership buttons use the short label Elite+. The employee-sheet request declares the supported Membership UI version after verifying its matching stylesheet is loaded; stale CSS is refreshed before showing interactive cards. Older open pages that do not declare a compatible version receive the complete read-only table instead of buttons their scripts cannot operate. Photo exports retain the complete Membership information.

On phones, standalone Arrival employees use the same briefing-sheet style for flight information, populated specials, Details and assigned team members. The original Time Record, Notes and Finish controls appear below the sheet, retaining their autosave, focus and permissions. Switching direction, account or screen size restores these controls to their original location when needed. Desktop Arrival, manager editors, quick tasks and archived/control-sheet formats retain their existing behavior.

`/briefing.html` replaces the Profile entry in the workspace sidebar. The account menu still provides Profile. Access requires an existing linked LAX/MU employee, using the same eligibility rules as Schedule. DEMO HAS, HAS OPS RAMP, and Headquarter accounts are excluded even when the selected workspace shows LAX / MU.

The heading and record date use today's date in America/Los_Angeles. Flight defaults to MU583 and aircraft type to 777-300; flight can be changed. Departure defaults to MU586. Arrival mobile sections are Flight, Details, Duty and Time; Departure uses Flight, Details and Duty.

## ETAB import

The existing ETAB advisory service calls `onAdvisorySent` after Discord acknowledges its message. The callback stores a parsed, flight/date-specific snapshot in `briefing_etab_snapshots`; failed Discord delivery does not import. No mailbox reads are triggered by Briefing. The existing ETAB service must be enabled and running for new imports.

Registration, ETA, gate, TTL PAX and crew use that snapshot until manually overridden. Manual corrections are saved per flight/date and survive later ETAB deliveries. Open pages receive stored snapshot changes through the live connection. On service startup the latest previously acknowledged Discord advisory is restored from persisted state or its original Gmail message, without posting it again. The delivered advisory also supplies the departure flight registration, gate and STD/ETD; arrival PAX and crew are not copied to departure. ETA preserves its local-time suffix. Arrival STA defaults to 0905.

## Editing and assignment

Lead and above can edit the sheet. Employees may edit plain-text Time Record and Arrival Notes. Editable fields and assignments are yellow, readonly fields neutral. Operational fields save automatically to `briefing_records`. Field comparisons reject concurrent overwrites. Changes are recorded in `briefing_audit` with the linked employee identity.

The desktop roster reads today's scheduled working employees, with avatars and a separate original-color shift badge. It exposes this assignment information, not another employee's calendar or private profile fields. Names can be dragged from the roster into a duty, moved between duties, or returned to the roster. Assigned names remain in the left roster so the same person can be assigned to multiple duties in Arrival and Departure. Each Arrival duty holds one person; dropping or selecting a replacement replaces its current assignment. Departure duties allow multiple people; dropping onto an occupied Departure duty appends that person; both nicknames remain visible in the slot and frozen exports. Each chip can be moved or removed independently. The same roster person remains available for other duties. Click a person and then a duty to assign; remove buttons return names. Duty inputs search the full eligible employee directory, including off-duty employees; users must select a suggestion. Unmatched names show a red border and cannot be saved. The left roster has no search box. Moves update both duties in one transaction.

Lead and above can edit the supplied shared contacts. Only LAKE and Tamsun (employee ids in `CLEARERS`, `has/server/briefing.js`) can use Clear. Both permissions are enforced by the API. Clear preserves the editable A59–A68 counter numbers and service types (including custom edits), and resets other input values and assignments for the current flight/date while preserving the flight/date identity and contact directory. Cleared ETAB values stay blank rather than reappearing on the next snapshot read.

## Report follow-ups

The Report Dashboard button appears only for authorized users while WWH is selected. Terrific Ten supports 1–200 entry rows through + row/− row controls at the bottom. Removing a populated last row requires confirmation; row edits are revision-checked, shared, and reflected in Excel exports while preserving the other original workbook parts.

## Local verification

Use Node 22 for the installed SQLite binary. Focused suites: `briefing.test.js`, `etabAdvisory.test.js`, `hasReportForms.test.js`, and `staffSchedule.test.js`. Browser suites: `briefing.browser.cjs`, `hasReportForms.browser.cjs`, `hasReportDashboard.browser.cjs`, and `staffSchedule.browser.cjs`. They use local fixture servers and mock Discord delivery; they do not send production messages.

## Archived reports

Lead and above can generate immutable PDF archives; eligible employees can preview and download saved reports. Lead and above can delete website archives, including their stored PDF and snapshot; external Discord and Drive copies remain. Reports retain the captured values after subsequent edits or Clear. The Arrival preview and PDF include Notes after Time Record; Contact Information and Instructions are excluded, including from the attached snapshot.

## Live updates and Finish delivery

Authenticated SSE updates synchronize fields, assignments, contacts and saved-report changes between open pages, with reconnect and polling fallback. Local drafts and focused inputs are preserved; concurrent same-field edits still use server comparisons.

The bot process starts `briefingAutoArchive`, which now consumes explicit Finish requests from `briefing_finish`. Filling the five Arrival times alone never schedules delivery. Finish requires all five nonblank Arrival times; Gate Lead Finish requires Lead or above. The server stores a one-minute deadline, shared across reloads/devices/restarts. The blue button shows `Finish in 0:59` inside the button; Cancel is available before the deadline. Completion stores the PDF and PNG, then shows a green Completed button. Clear cancels a pending countdown. Generation and external delivery failures retry independently; completed jobs never regenerate or resend acknowledged messages.

Arrival posts its briefing PNG to Discord 1563411695936864447. Gate Lead posts only the control-sheet PNG to 1252032370920656907, excluding document preparation, contacts, boarding instructions and office-file guidance. Both save a full Briefing PDF to Drive folder 1NX1WCsYZqNvdz57J8oGb7h1yQWyt_O1S, named `YYYY-MM-DD FLIGHT ARRIVAL BRIEFING SHEET.pdf` or `YYYY-MM-DD FLIGHT DEPARTURE BRIEFING SHEET.pdf`. Gate Lead has a live PNG Preview tab. Delivery retries reuse a reserved Drive ID; ambiguous Discord sends reconcile against nonce/attachment metadata instead of blindly reposting. The old five-minute Arrival scan is disabled.

Production stops the previous fixed-time ARRIVAL spreadsheet export; the existing DEPARTURE schedule continues. The existing Google identity must have write access to the destination folder and the bot must have attachment-send/history access to the channel. Local tests mock external delivery and do not post to production services.


## Departure briefing

Departure opens MU586 with the same shared editing, live updates, directory search and drag/drop assignments as Arrival. Direction is stored with the flight/date record. Its Flight Information, F/J/Y configuration/booking/infants, calculated TTL/PLF and special passenger fields are followed by three Time Check cards and Details. Time Check uses the current Los Angeles date: +2 days, +11 days and EDATE-equivalent minus 21 years (clamping leap day).

Team Assignment switches between Counter and Gate. Counter positions A59–A68 form one vertical list; desk numbers and service labels are editable. Gate provides two boarding and two passport-check slots, plus lead/assist, pre-board, bag/boxcount, spotter, announcement, lounge/wheelchair and jet bridge. Only Gate Lead and Gate Assist have time inputs. No RADIO controls are shown. Departure reports capture both Counter and Gate and their time values; the existing scheduled spreadsheet departure delivery remains unchanged.

Three right-edge reference tabs open Membership, Important Info and Price panels, organized from the supplied operational reference. They are reference content, not external data lookups. Membership separates tiers and cabin benefits. Important Info separates name checks from document/itinerary handling. Price separates routes, upgrades and special baggage, with No Cash and the supplied special-baggage conversion rate.


Arrival Contact Information and Instructions open from English side tabs aligned to the sheet border, using the original shared contact save and per-flight instruction autosave. Membership omits ordinary/Explorer tiers; Lead and above can edit shared membership text with revision protection and audit. Config F/J/Y is editable only by Duty Manager, Business Manager, Airport/Operations/General/Regional Manager roles (including legacy Manager), with plain values for other roles. Clear preserves Config for anyone without that permission. PLF is adult F+J+Y divided by 313, excluding infants and independent of Config. Missing ETAB shows no waiting message. Cards share a consistent spacing scale, and mobile PAX Booking uses the same card frame as Flight Information.

Counter and Gate appear together on desktop (side by side when space permits); phones retain the segmented switch.


Built-in reference copy and membership tiers use English. Previously saved copies of the original bilingual membership labels are normalized on display while retaining custom edits. Arrival shows only Contact Information and Instructions tabs; Departure shows Membership, Important Info and Price, each with a distinct color. All assignment fields, including the first four Counter roles and Arrival roles, share the Search or drag employee hint for editors. Read-only views show names or an empty marker without personnel input boxes. Lead and above can rename Gate positions; labels save per flight/date and are included in archived reports.


Important Info and Price share the reference editor authorization with Membership. Lead and above may edit built-in text or add structured title/body cards; revisions reject concurrent saves and ordinary employees remain read-only. Content is rendered as text rather than stored HTML. Reference tabs stay visible below the header during scrolling. Empty duties show no dash. Departure leaves every scheduled person in the roster even after assignment, allowing the same employee in multiple roles; Arrival also supports repeated use of the same roster person.

Departure STD defaults to 1130; the departure time from ETAB, including a line labeled STD, fills ETD. The automatic departure registration follows the effective Arrival registration (including manual Arrival corrections). ETAB snapshots and automatic archive scans use the employee database that owns Briefing records, not the separate PBB operations database. The account selector uses a white aircraft on a green circle; Briefing/Schedule visibility is limited to authenticated LAX/MU scope and is re-evaluated after account switches.


The account selector now has no aircraft icon. Gate position labels use raised Counter-style badges with wrapped editable text. The left roster displays nickname when available while preserving canonical employee identity for assignments. Departure includes a blue/white GATE LEAD side tab separated from Price by one tab-height gap; it opens the Gate Lead Control Sheet.


Arrival includes a Lost and Found side panel with three tabs: Delay Bag (AHL), Damage Bag (DPR), and Baggage Pick-up Info. The supplied checklist, delivery-address requirements, MU damage handling/contact and A68 pickup location/hours are shown as reference content.

The Gate Lead panel now contains a sample control sheet. All editable entries are grouped in two top cards (Operational Times; Final PAX / Delay Announcements); Information / Instructions and Common Contacts are separate tabs, with a compact Preview tab containing only control-sheet data. Current Gate Lead and Gate Assist display from the departure assignments using their shown names/nicknames. Date, flight, gate and existing contact numbers are sourced from Briefing. Hardcopy # is omitted. Entries share flight/date autosave, concurrent-field checks and existing Lead-and-above edit permissions. The final count totals F/J/Y plus INF.


Gate Lead now shows only the two entry cards under Control Entries, with F/J/Y/INF in one row. Document preparation, boarding checks and office-file guidance are under Information / Instructions. Common Contacts uses the six numbers supplied for Gate operations. Lost and Found text is editable by Lead and above through revision-checked shared reference values; employees remain read-only.

Report snapshots capture assignment nicknames separately from canonical stored employee names, so new PDF reports and previews show the same frozen display names. Discord archive posts show `✅ document archive`; deduplication uses the nonce/attachment description and recognizes older body markers. Drive failure does not block Discord delivery. Briefing Drive uploads reuse the existing user-authorized Drive adapter, and unusable legacy service-account reserved IDs are replaced before retrying upload.

Departure PDF and HTML report previews arrange Team Assignment into parallel Counter and Gate columns. Each column keeps its own role/name rows, including multiple frozen nicknames and Gate Lead/Assist times.

Gate Lead control entries and Finish are editable by Lead and above, or employees assigned to Gate Lead / Gate Assist on today's departure briefing in Los Angeles. Server permissions check current assignments on each write; removing an assignment immediately revokes that employee's control-edit permission. This does not grant general Briefing or assignment-edit access.

## Arrival Notes

The Arrival Time panel includes a separate Notes box below Time Record. Eligible employees can edit up to 5,000 characters with autosave and stale-field protection. Notes are stored per flight/date, included in newly generated Arrival reports, and cleared with Clear. They do not add a sixth required Finish field or change Departure editing permissions. Older report snapshots without a Notes field retain their previous section list.


The flight selection page has compact Arrival Time Record and Gate Lead Control Sheet shortcuts between flight cards and the service row. Both use clipboard icons. They load independently of the SY flight list, using today's shared MU583 Arrival and MU586 Departure records rather than the selected flight. Arrival is shown to staff with today's A shift or Lead and above; Gate is shown to today's assigned Gate Lead/Assist or Lead and above. Lead and above retain the Arrival shortcut even without an A shift.

The shortcuts open focused same-origin forms in a dialog with the existing auto-save, explicit Save and Finish controls. Finish submission hides the corresponding shared shortcut during pending/processing/completed states; cancellation restores it. Closing flushes outstanding edits first. Availability refreshes independently, on focus and periodically, and server-derived permissions revoke an open task when its assignment changes. Existing Briefing links, pages and flight selection remain unchanged.


## Shared account access and briefing photos

Briefing and Schedule accept LAX / MU in Main Account, 2nd Account, or 3rd Account, independent of the currently selected assigned workspace. Navigation uses the same membership rule. Existing employee exclusions and title-based editing permissions still apply.

Take photo downloads the current saved flight/date as a single PNG, after flushing local edits. Arrival includes Flight Information, Passenger Information, Details, Team Assignment, Time Record, and Notes. Departure includes Flight Information, PAX Booking, Special Information, Time Check, Details, Counter Assignment, and Gate Assignment. Gate Lead Control Sheet operational times, final counts, and delay announcements are excluded from this download. The image expands vertically for long content, including all sections on mobile. Taking a photo does not archive a report, start Finish, or send to Discord/Drive. Existing Gate Lead preview and Finish images remain separate.


## Camera save and report presentation

The camera icon sits between the date and Arrival/Departure controls. Touch devices that support PNG file sharing open the native save/share menu; the user chooses Save Image / Add to Photos. A website cannot silently write to the system photo library. If file sharing is unsupported or its activation expires while rendering, a preview supports long-press saving, a fresh native-menu button where supported, and image download. Cancelling native sharing does not trigger a download. Desktop clicks download directly.

Empty, dash-only and numeric-zero Special values are hidden in employee view and newly rendered reports/images. Managers retain all entry controls. A fully empty special section is omitted. Departure reports place the F/J/Y Config/PAX/INF table on the left and populated Special Information on the right, with TTL PAX and PLF below the booking table. PDF, HTML preview, and photo use one shared drawing layout. Existing archived PDF bytes are unchanged.

Departure STD and Gate Lead Boarding complete entry controls are removed, along with their report/image display. Existing persisted values are not deleted. The legacy Google Sheets PDF sender is retired; website Finish remains enabled.


Arrival Team Assignment omits unstaffed roles in employee view and newly rendered reports/photos; manager assignment slots remain available. If no Arrival roles are staffed, the exported Team Assignment section is omitted. Departure photos now use one Team Assignment heading with Counter on the left and Gate on the right, matching the existing PDF/preview tables. Each row places the role beside its assigned names, preserves custom labels, nicknames, multiple assignees and Gate Lead/Assist times, and expands for wrapped text. Departure unstaffed rows remain visible.

Departure PAX Booking uses the latest SY R reservation counts for the exact flight and date, mapped to F / J / Y. Manual PAX entries take precedence; clearing an entry restores its SY value. Config and INF remain manually controlled. TTL PAX and PLF use the displayed booking values, and generated reports use the same SY fallback. Missing or incomplete SY does not borrow another flight or day's counts.

Departure camera-save PNGs use a compact two-column summary: PAX Booking, populated Special Information and Time Check down the left; Price on the right. The baggage/seats table shares labels across US–China and international price columns, with upgrade and special-baggage tables paired underneath. Saved Price headings, labels, amounts and added cards are read from the current shared reference. Long text expands the summary before Details and Team Assignment begin. Arrival photos and the PDF/report summary retain their existing layouts.
