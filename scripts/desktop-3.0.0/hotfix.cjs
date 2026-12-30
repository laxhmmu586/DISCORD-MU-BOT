'use strict';
// BUNDLED_WEB(3.0.0 app-source/web) OUTPUT(new dir). Writes OUTPUT/web with only the files
// the 3.0.0 hotfix changes, for publish.cjs (hotfix.root = OUTPUT/web). Keep every earlier
// edit here: a hotfix is always applied to the bundled 3.0.0 web, not to the previous hotfix.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const ID = '3.0.0-35-boarding-panel';
const SOURCE = path.join(__dirname, 'hotfix');
// WCH: a permanent fourth card above the rail (placed by a1-glass-header.css). It counts like the
// iOS app's WCH tile: passengers with a boarding number and WCHR, WCHS or WCHC in their record.
// data-index 14 was free, so the other cards keep their numbers.
const WCH_NODE = `              <button class="node" type="button" data-index="14" data-key="WCH" data-timeline-side="top" data-label="WCH" data-status="pending" data-time="----"><span class="node-icon" aria-hidden="true"><svg class="a1-icon" viewBox="0 0 24 24"><path d="M10 2.5a1.6 1.6 0 1 1 0 3.2 1.6 1.6 0 0 1 0-3.2z M10 8.5v6.5h5.5l2.5 5h2 M10 11h5 M7.2 11.6a5.2 5.2 0 1 0 7.3 6.9"/></svg></span><span class="node-label">WCH</span><span class="node-value" aria-hidden="true"></span></button>
`;
const WCH_ROWS = `      const WCH_CODES = ["WCHR", "WCHS", "WCHC"];
      const withWch = (rows) => rows
        .map((row) => ({ ...row, wch: WCH_CODES.find((code) => (row.specialServices || []).includes(code)) }))
        .filter((row) => row.wch);
      function wchRows(sy = currentSy) {
        return withWch(allPassengerRecords(sy)).sort((a, b) => String(a.bn).localeCompare(String(b.bn)));
      }
      function wchRowsWithoutBn(sy = currentSy) {
        const known = new Set(allPassengerRecords(sy).map(passengerName));
        return withWch((sy?.seatMapRecords || []).filter((row) => !Number(row.bn) && !known.has(passengerName(row))));
      }

      function renderWchPanel() {
        const rows = wchRows();
        const waiting = wchRowsWithoutBn();
        const columns = [{ label: "BN", value: (row) => (Number(row.bn) ? \`BN\${row.bn}\` : "") }, { label: "Name", value: passengerName }, { label: "Seat", value: (row) => row.seat }, { label: "WCH", value: (row) => row.wch }];
        const stats = [\`Total \${rows.length}\`, ...WCH_CODES.map((code) => \`\${code} \${rows.filter((row) => row.wch === code).length}\`)].map((text) => \`<span>\${text}</span>\`).join("");
        renderPanel("WCH", currentSy?.flightNo || "SY", \`<div class="panel-stats">\${stats}</div>\${rowsTable(rows, columns, "No WCH records found.")}\${waiting.length ? \`<p class="panel-muted">No boarding number yet, not in the total: \${waiting.length}</p>\${rowsTable(waiting, columns)}\` : ""}\`);
        setPanelPassengerRows(rows);
      }
`;
const WCH_EDITS = [
  ['              <button class="node" type="button" data-index="15" data-key="DUP_NAME"', WCH_NODE + '              <button class="node" type="button" data-index="15" data-key="DUP_NAME"'],
  [/      function renderWchPanel\(\) \{\r?\n[\s\S]*?\r?\n      \}\r?\n/, WCH_ROWS],
  ['          if (key === "NBRD") node.hidden = nbrdCount === 0;', `          if (key === "WCH") {
            const ready = Boolean(sy.seatMapRecords?.length || sy.bnAudit?.length);
            node.dataset.status = ready ? "done" : "pending";
            node.dataset.time = ready ? String(wchRows(sy).length) : "----";
            return;
          }
          if (key === "NBRD") node.hidden = nbrdCount === 0;`],
  ['        if (key === "NBRD") { hideTimelineNodeCard(); return renderNbrdPanel(); }', `        if (key === "NBRD") { hideTimelineNodeCard(); return renderNbrdPanel(); }
        if (key === "WCH") { hideTimelineNodeCard(); return renderWchPanel(); }`],
  // Without this the count would not follow a refresh that changes nothing else.
  ['sy.wchList || [], sy.infTicketAudit', 'wchRows(sy).map((row) => [row.bn, row.wch]), sy.infTicketAudit'],
];
// Cards that are not done are red (a1-glass-header.css), but only once flight data is shown: until then
// every card is "pending" and stays grey.
const READY_EDITS = [
  [/ +nodes\.forEach\(\(node\) => \{(?=\r?\n +node\.dataset\.status = "pending";)/, (line) => line.replace(/^ +/, '$&delete document.body.dataset.syReady;\n$&')],
  ['        let previousStarted = true;', '        document.body.dataset.syReady = "true";\n        let previousStarted = true;'],
];
// One row of cards under the rail: the former top cards go in between the others. The page looks a card
// up by its position, so data-index is numbered again in the new order.
const ONE_ROW = [['MEAL_ORDER', 'CREW_APIS'], ['INF_TKT', 'NEXTDAY_INFO'], ['TKT', 'INF_TKT'], ['WCH', 'CHD']];
function oneRow(block) {
  const cards = block.match(/ *<button class="node"[\s\S]*?<\/button>\r?\n/g);
  assert.equal(cards.join(''), block, 'index.html: unexpected text between the timeline cards');
  const at = (key) => { const index = cards.findIndex((card) => card.includes(`data-key="${key}"`)); assert(index >= 0, 'index.html: no card ' + key); return index; };
  for (const [key, after] of ONE_ROW) { const [card] = cards.splice(at(key), 1); cards.splice(at(after) + 1, 0, card.replace(' data-timeline-side="top"', '')); }
  return cards.map((card, index) => card.replace(/data-index="\d+"/, `data-index="${index}"`)).join('');
}
// LBS sidebar: the client's Settings button (desktop-ui.js) looks like Form / Refresh / Logout, and
// is only its icon when the sidebar is folded.
const GEAR = encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#345780" stroke-width="1.8" stroke-linecap="round"><path d="M3 6h10.5m5 0H21M3 12h2.5m5 0H21M3 18h10.5m5 0H21"/><circle cx="16" cy="6" r="2.5"/><circle cx="8" cy="12" r="2.5"/><circle cx="16" cy="18" r="2.5"/></svg>');
const LBS_SETTINGS = `<style>
#mufc-settings-button { display:grid!important; grid-template-columns:26px 1fr; align-items:center; flex:none; width:100%; height:auto!important; margin-top:-13px; padding:10px 13px!important; border:0!important; border-radius:10px!important; background:transparent!important; color:#345780!important; font-size:14px; font-weight:750; text-align:left; box-shadow:none; }
#mufc-settings-button:hover { background:#ffffffb3!important; color:#14549c!important; }
#mufc-settings-button::before { content:""; width:19px; height:19px; background:url("data:image/svg+xml,${GEAR}") center/contain no-repeat; }
body.sidebar-collapsed .brand { flex:none; align-self:center; }
.brand-me { display:none; }
@media (min-width:841px) {
  body.sidebar-collapsed .brand:has(.brand-me.is-ready)::after { display:none; }
  body.sidebar-collapsed .brand-me.is-ready { display:grid; place-items:center; width:38px; height:38px; overflow:hidden; border-radius:999px; background:#245fce; color:#fff; font-size:16px; letter-spacing:0; }
}
.brand-me img { display:block; width:100%; height:100%; object-fit:cover; }
body.sidebar-collapsed #mufc-settings-button { grid-template-columns:1fr; justify-items:center; padding:11px 8px!important; font-size:0; }
@media (max-width:840px) { #mufc-settings-button,body.sidebar-collapsed #mufc-settings-button { width:auto; margin-top:0; grid-template-columns:26px auto; font-size:14px; } }
</style>
</head>`;
// Folded sidebar: the circle on top shows the signed-in person's profile photo, or the first letter of
// the name without one. It stays "LAKE" when nobody is signed in or the server does not answer.
const LBS_AVATAR = `    async function showSidebarAvatar(email) {
      const box = document.querySelector('.brand-me');
      if (!email) { box.classList.remove('is-ready'); return; }
      try {
        const response = await fetch(\`\${apiBase}/cbs-avatars?who=\${encodeURIComponent(email)}\`, { cache:'no-store' });
        if (!response.ok) return;
        const people = await response.json(), photo = people.avatars?.[email] || '', name = String(people.names?.[email] || email);
        box.textContent = name.trim().charAt(0).toUpperCase();
        if (/^data:image\\/(png|jpeg|webp);base64,/.test(photo)) {
          const img = document.createElement('img');
          img.src = photo; img.alt = '';
          box.replaceChildren(img);
        }
        box.classList.add('is-ready');
      } catch {}
    }
    if (window.firebase?.apps?.length) firebase.auth().onAuthStateChanged((user) => showSidebarAvatar(user?.email || ''));
    async function loadActivityAvatars() {`;
const EDITS = {
  // No "Arrival Time Record" / "Gate Lead Control Sheet" buttons on the flight card.
  'flights.html': [['<script defer src="/flight-briefing.js"></script>', ''],
    // Select Your Flight: the sapphire glass flight card (a1-sapphire-flight.css), after desktop-a1.css.
    ['<body class="is-loading airport-scene">', '<body class="is-loading airport-scene"><link rel="stylesheet" href="/a1-sapphire-flight.css"><link rel="stylesheet" href="/a1-sapphire-button.css">']],
  // STANDBY LIST: wide Name, wider Ticket number, narrow Class and Time (screen and print).
  'flight-forms.css': [[
    '.flight-form-sheet[data-template="2"] tbody tr { height: 13mm; }',
    `.flight-form-sheet[data-template="2"] tbody tr { height: 13mm; }
.flight-form-sheet[data-template="2"] table { table-layout: fixed; }
.flight-form-sheet[data-template="2"] thead th:nth-child(1) { width: 4%; }
.flight-form-sheet[data-template="2"] thead th:nth-child(2) { width: 35%; }
.flight-form-sheet[data-template="2"] thead th:nth-child(3) { width: 25%; }
.flight-form-sheet[data-template="2"] thead th:nth-child(4) { width: 8%; }
.flight-form-sheet[data-template="2"] thead th:nth-child(5) { width: 9%; }`]],
  // Flight Control header: in <body>, so it follows desktop-a1.css, which the client adds last in <head>.
  'index.html': [['<body class="is-loading airport-scene">', '<body class="is-loading airport-scene"><link rel="stylesheet" href="/a1-glass-header.css"><link rel="stylesheet" href="/a1-boarding.css">'], ...WCH_EDITS, ...READY_EDITS,
    [/ *<button class="node"[\s\S]*<\/button>\r?\n(?= *<article class="node-card")/, oneRow],
    // Timeline icons like the iOS app's tiles; the Boarding panel with the live boarding numbers.
    ['</body>', '<script defer src="/a1-app-icons.js"></script><script defer src="/a1-boarding.js"></script></body>']],
  // Login: the sapphire glass panel (a1-sapphire-login.css), after desktop-a1.css.
  'login.html': [['<body class="login-orbit airport-scene">', '<body class="login-orbit airport-scene"><link rel="stylesheet" href="/a1-sapphire-login.css"><link rel="stylesheet" href="/a1-sapphire-button.css">']],
  // LBS Shipment: FedEx invoice and price. Missing Bag Report: no Airline and Source columns.
  'cbs.html': [...require('./hotfix/cbs-fedex-invoice.cjs'), ['</head>', LBS_SETTINGS],
    ['<a class="brand" href="/flights.html">LAKE</a>', '<a class="brand" href="/flights.html" aria-label="LAKE">LAKE<span class="brand-me" aria-hidden="true"></span></a>'],
    ['    async function loadActivityAvatars() {', LBS_AVATAR],
    // Current Stage "Final Destination make Report": emails the passenger, then closes the case.
    ["      { key:'lost', text:'Lost' },", "      { key:'lost', text:'Lost' },\n      { key:'final_destination', text:'Final Destination make Report' },"],
    ["      if (/close/.test(text)) return 'closed';", "      if (/^final[\\s_-]*destination/.test(text)) return 'final_destination';\n      if (/close/.test(text)) return 'closed';"],
    ["      if (event.key === 'lost') return 'Lost Baggage - Case Closed';", "      if (event.key === 'lost') return 'Lost Baggage - Case Closed';\n      if (event.key === 'final_destination') return 'Final Destination make Report';"],
    ["        ['lost', label('Lost baggage notification email', '行李遗失通知邮件')],", "        ['lost', label('Lost baggage notification email', '行李遗失通知邮件')],\n        ['final_destination', label('Final destination report email', '最终目的地申报邮件')],"],
    ["      if (key === 'lost') return '';", "      if (key === 'lost') return '';\n      if (key === 'final_destination') return `<small>${label('Emails the passenger to file the report at the final destination, then closes the case.', '会发邮件请旅客在最终目的地申报，然后自动结案。')}</small>`;"],
    ['        const closed = worldTracer && isClosedCase(row) ?', `        const finalDestination = chronological.filter((event) => event.key === 'final_destination').at(-1);
        if (finalDestination) return [created || pending('create', 'Create Case'), ...(worldTracer ? [worldTracer] : []), finalDestination, (isClosedCase(row) && chronological.filter((event) => event.key === 'closed').at(-1)) || pending('closed', 'Case Close')];
        const closed = worldTracer && isClosedCase(row) ?`],
    // Missing Bag Report: Create Rush and Acknowledge side by side instead of one above the other.
    ['.missing-actions { display:flex; gap:8px; flex-wrap:wrap; align-items:center; justify-content:flex-start; max-width:100%; }\n    .missing-actions button { padding:10px 14px; white-space:normal; }',
      '.missing-actions { display:flex; gap:8px; flex-wrap:nowrap; align-items:center; justify-content:flex-end; max-width:none; }\n    .missing-actions button { padding:10px 14px; white-space:nowrap; }'],
    ['<th>Airline</th><th>Source</th><th>Status</th>', '<th>Status</th>'],
    ["<td>${escapeHtml(row.airline)}</td><td>${escapeHtml(row.sourceAttachment || '-')}</td><td>${escapeHtml(status)}</td>", '<td>${escapeHtml(status)}</td>'],
    // Chat-style comments, + panel, editable Delivery Information.
    ...require('./hotfix/cbs-chat.cjs')],
};
// Settings button: the sliders icon on every page (a1-settings-icon.css). LBS (cbs.html) styles it
// in its sidebar; reports.html only redirects.
const SETTINGS_PAGES = ['404', 'admin', 'attendance-request', 'attendance', 'baggage', 'briefing', 'cbs-form', 'flights', 'has-form', 'has-pbb-dashboard', 'has-pbb', 'has-report-dashboard', 'has-report', 'index', 'info', 'irr', 'login', 'lounge', 'mu-report', 'notes', 'pir-form', 'profile', 'read-sign', 'report', 'request', 'schedule', 'ticket-exchange-report', 'uniform'];
// Profile for @mu.com logins: their own photo.
for (const [name, list] of Object.entries(require('./hotfix/mu-photo.cjs'))) (EDITS[name] ||= []).push(...list);
for (const page of SETTINGS_PAGES) (EDITS[page + '.html'] ||= []).push(['</body>', '<link rel="stylesheet" href="/a1-settings-icon.css"></body>']);
// New files. Clients refuse a hotfix with a file named desktop-*, flight-session.js or assets/firebase/*.
const ADD = ['a1-glass-header.css', 'a1-glass-header.svg', 'a1-warning-glass.svg', 'a1-app-icons.js', 'a1-boarding.js', 'a1-boarding.css', 'a1-sapphire-login.css', 'a1-sapphire-login.svg', 'a1-sapphire-flight.css', 'a1-sapphire-button.css', 'a1-settings-icon.css', 'lbs-chat.js', 'lbs-chat.css'];
// Bundled 3.0.0 files replaced whole. desktop-a1.css (not changeable by a hotfix) shows this picture on
// the login, Select Your Flight and Flight Control pages: the blue clouds instead of the lake.
// mufc-logo-light.png is the wordmark in the window bar, the top bars and the login card.
const REPLACE = ['assets/a1/lake-background.webp', 'assets/a1/mufc-logo-light.png'];
function build(web, out) {
  const save = (name, data) => { const target = path.join(out, 'web', name); fs.mkdirSync(path.dirname(target), { recursive: true }); fs.writeFileSync(target, data); };
  assert(!fs.existsSync(out), 'Output must be new');
  for (const [name, list] of Object.entries(EDITS)) {
    let text = fs.readFileSync(path.join(web, name), 'utf8');
    for (const [from, to] of list) { assert.equal(text.split(from).length, 2, name + ': 3.0.0 text not found once: ' + from); text = text.replace(from, typeof to === 'function' ? to : () => to); }
    save(name, text);
  }
  for (const name of ADD) { assert(!fs.existsSync(path.join(web, name)), name + ': already in 3.0.0'); save(name, fs.readFileSync(path.join(SOURCE, name))); }
  for (const name of REPLACE) { assert(fs.existsSync(path.join(web, name)), name + ': not in 3.0.0'); save(name, fs.readFileSync(path.join(SOURCE, name))); }
  return { id: ID, files: [...Object.keys(EDITS), ...ADD, ...REPLACE] };
}
if (require.main === module) console.log(JSON.stringify(build(...process.argv.slice(2, 4).map(p => path.resolve(p)))));
module.exports = { build, ID, EDITS, ADD, REPLACE, LBS_SETTINGS, LBS_AVATAR };
