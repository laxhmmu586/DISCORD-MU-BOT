'use strict';
// BUNDLED_WEB(3.0.0 app-source/web) OUTPUT(new dir). Writes OUTPUT/web with only the files
// the 3.0.0 hotfix changes, for publish.cjs (hotfix.root = OUTPUT/web). Keep every earlier
// edit here: a hotfix is always applied to the bundled 3.0.0 web, not to the previous hotfix.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const ID = '3.0.0-4-sapphire-gate';
const SOURCE = path.join(__dirname, 'hotfix');
const EDITS = {
  // No "Arrival Time Record" / "Gate Lead Control Sheet" buttons on the flight card.
  'flights.html': [['<script defer src="/flight-briefing.js"></script>', '']],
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
  'index.html': [['<body class="is-loading airport-scene">', '<body class="is-loading airport-scene"><link rel="stylesheet" href="/a1-glass-header.css">']],
};
// New files. Clients refuse a hotfix with a file named desktop-*, flight-session.js or assets/firebase/*.
const ADD = ['a1-glass-header.css', 'a1-glass-header.svg'];
function build(web, out) {
  const save = (name, data) => { const target = path.join(out, 'web', name); fs.mkdirSync(path.dirname(target), { recursive: true }); fs.writeFileSync(target, data); };
  assert(!fs.existsSync(out), 'Output must be new');
  for (const [name, list] of Object.entries(EDITS)) {
    let text = fs.readFileSync(path.join(web, name), 'utf8');
    for (const [from, to] of list) { assert.equal(text.split(from).length, 2, name + ': 3.0.0 text not found once'); text = text.replace(from, () => to); }
    save(name, text);
  }
  for (const name of ADD) { assert(!fs.existsSync(path.join(web, name)), name + ': already in 3.0.0'); save(name, fs.readFileSync(path.join(SOURCE, name))); }
  return { id: ID, files: [...Object.keys(EDITS), ...ADD] };
}
if (require.main === module) console.log(JSON.stringify(build(...process.argv.slice(2, 4).map(p => path.resolve(p)))));
module.exports = { build, ID, EDITS, ADD };
