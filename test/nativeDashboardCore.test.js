// The iOS Flight Control page (mobile/ios/App/App/dashboard-core.js) follows the dashboard page.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const read = (file) => fs.readFileSync(require.resolve(file), 'utf8').replace(/\r\n/g, '\n');
const core = read('../mobile/ios/App/App/dashboard-core.js');
const html = read('../public/public/index.html');

function dashboard(saved = '{}') {
  const context = vm.createContext({});
  vm.runInContext(core, context);
  const dash = vm.runInContext('dash', context);
  dash.reset('SY MU586', saved);
  dash.setUser('Operator');
  return dash;
}
const passenger = (bn, more) => ({ bn, name: `TEST/PAX${bn}`, seat: '40A', passportNo: `P${bn}0000`, ticketNo: `781${bn}`, dob: '01JAN90', ageYears: 36, ...more });
const flight = () => ({
  flightNo: 'MU586', flightDate: '21DEC26', gate: '207', bdt: '1045', ed: '1130', aircraftType: '777-773L', aircraftRegistration: 'B7349',
  reservationTicketed: ['', '0', '0', '2'], checkedIn: ['', '000', '000', '003'], checkedInTicketed: ['', '000', '000', '003'],
  spml: { email: { found: true, cabinCounts: { F: 0, J: 0, Y: 2 }, countsByCabin: { Y: {} } }, preorderByCabin: {} },
  crewApis: { steps: [{ key: 'crewApis', complete: true, time: '0900' }, { key: 'gdCheck', searched: true }, { key: 'nextDayInfo' }] },
  fscRateSheetSync: { rate: '7.1', skipped: false }, infTicketAudit: [], boardingNbrdVersion: 3,
  chdList: [{ bn: '001', hasChdCode: true }], govAqq: { passportCodeIssues: ['002'] },
  seatMapRecords: [],
  bnAudit: [passenger('001'), passenger('002'), passenger('003', { ticketNo: '', passengerRecord: { gateComments: ['CKIN NBRD DOCS'] } })],
});
const view = (dash) => JSON.parse(dash.view());
const tile = (dash, key) => view(dash).tiles.find((item) => item.key === key);
const blocks = (dash, key, type) => JSON.parse(dash.panel(key)).blocks.filter((block) => !type || block.type === type);

test('the copied rules are the same as in index.html', () => {
  const copy = core.split('---- copied from index.html ----\n')[1].split('  // ---- end of copy ----')[0];
  const functions = copy.split(/\n(?=  function )/).map((part) => part.trimEnd()).filter(Boolean);
  assert.equal(functions.length, 64);
  for (const part of functions) {
    const name = part.match(/function (\w+)/)[1];
    // A name declared twice on the page runs as its last declaration.
    const last = html.slice(html.lastIndexOf(`      function ${name}(`));
    assert.ok(last.startsWith(part.replace(/^  /gm, '      ') + '\n'), name);
  }
});

test('tiles show the flight state', () => {
  const dash = dashboard();
  assert.equal(view(dash).ready, false);
  assert.equal(dash.load(JSON.stringify({ sy: flight() })), 'changed');
  assert.equal(dash.load(JSON.stringify({ sy: flight() })), 'same');
  const shown = view(dash);
  assert.deepEqual([shown.kicker, shown.flight, shown.gate, shown.bdt, shown.etd], ['777-773L | B7349', 'MU586 / 21DEC26', '207', '1045', '1130']);
  assert.deepEqual(shown.tiles.map((item) => item.key), ['CREW_APIS', 'GD_CHECK', 'MEAL_ORDER', 'FSC', 'NEXTDAY_INFO', 'NET', 'TKT', 'INF_TKT', 'MISSING_BAG', 'CHD', 'GOV', 'WEBEDI', 'DUP_NAME', 'DUP_BAG', 'NBRD', 'WCH', 'CCL', 'CC', 'INITIAL_FLIGHT', 'BDT_CHG']);
  const status = Object.fromEntries(shown.tiles.map((item) => [item.key, item.status]));
  assert.deepEqual([status.CREW_APIS, status.GD_CHECK, status.FSC, status.NEXTDAY_INFO, status.CHD, status.GOV, status.WEBEDI, status.MEAL_ORDER, status.INF_TKT],
    ['done', 'issue', 'done', 'pending', 'done', 'done', 'issue', 'done', 'done']);
  assert.equal(status.TKT, 'done');
  assert.equal(tile(dash, 'WEBEDI').count, '1');
  assert.equal(status.MISSING_BAG, 'pending');
  dash.setMissingBags(JSON.stringify({ rows: [{ bagTag: 'MU1' }, { bagTag: 'mu1', acknowledgedAt: 'x' }, { bagTag: 'MU2' }] }));
  assert.equal(tile(dash, 'MISSING_BAG').count, '1');
  assert.deepEqual(shown.nbrdSync.body, { entries: [{ bn: '0003', detail: 'CKIN NBRD DOCS' }], replace: true, version: 3 });
});

test('all 20 tiles show on every flight, and WCH counts wheelchair passengers', () => {
  const dash = dashboard(), sy = flight();
  sy.flightNo = 'MU5001';
  sy.bnAudit[0].specialServices = ['VIP', 'WCHR'];
  sy.bnAudit[1].passengerRecord = passenger('002', { specialServices: ['WCHC'] });
  sy.seatMapRecords = [passenger('001', { specialServices: ['WCHR'] }), { bn: '', name: 'TEST/LATE', seat: '50A', specialServices: ['WCHS'] }];
  dash.load(JSON.stringify({ sy }));
  assert.equal(view(dash).tiles.length, 20);
  assert.deepEqual([tile(dash, 'INITIAL_FLIGHT').status, tile(dash, 'DUP_NAME').status, tile(dash, 'DUP_BAG').value], ['pending', 'done', 'CLEAR']);
  assert.deepEqual([tile(dash, 'WCH').status, tile(dash, 'WCH').count], ['done', '2']);
  assert.deepEqual(blocks(dash, 'WCH', 'stats')[0].items.map((item) => item.text), ['Total 2', 'WCHR 1', 'WCHS 0', 'WCHC 1']);
  const [listed, waiting] = blocks(dash, 'WCH', 'table');
  assert.deepEqual([listed.rows.length, waiting.rows], [2, [['-', 'TEST/LATE', '50A', 'WCHS']]]);
});

test('the review account sees the same tiles as staff, without names or document numbers', () => {
  const { withoutDocuments } = require('../etermLog'), { mask, ALL_WORDS } = require('../reviewAccount');
  const record = (bn, name, passportNo, more) => ({ bn, passengerRecord: passenger(bn, { name, passportNo, ...more }) });
  const sy = { ...flight(), bnAudit: [
    record('001', 'ZHANG/SANMR', 'E11111111', { specialServices: ['WCHR'] }), record('002', 'ZHANG/SAN', 'E22222222'),
    record('003', 'WANG/WU', 'E33333333'), record('004', 'WANG/WU', 'E33333333'), record('005', 'LI/SI', 'E44444444', { psmLines: ['PSM-LI/SI WCHR'] }),
  ] };
  const shown = JSON.parse(JSON.stringify(mask(withoutDocuments(sy), ALL_WORDS)));
  assert.doesNotMatch(JSON.stringify(shown), /ZHANG|WANG|LI\/SI|E\d{8}/);
  const staff = dashboard(), review = dashboard();
  staff.load(JSON.stringify({ sy })); review.load(JSON.stringify({ sy: shown }));
  for (const key of ['DUP_NAME', 'CHD', 'WCH']) assert.deepEqual(tile(review, key), tile(staff, key), key);
  assert.equal(tile(staff, 'WCH').value, '1');
  assert.equal(tile(staff, 'DUP_NAME').count, '2');
});

test('acknowledging a warning closes it for this person only', () => {
  const dash = dashboard();
  dash.load(JSON.stringify({ sy: flight() }));
  assert.equal(view(dash).openWarnings, 1);
  const card = blocks(dash, 'WARNING', 'cards')[0].items[0];
  assert.equal(card.badge, 'NO TICKET');
  dash.acknowledged(card.key, JSON.stringify({ acknowledgements: [{ by: 'Someone' }] }));
  assert.equal(view(dash).openWarnings, 1);
  dash.acknowledged(card.key, JSON.stringify({ acknowledgements: [{ by: 'operator' }] }));
  assert.equal(view(dash).openWarnings, 0);
  const nbrd = blocks(dash, 'NBRD', 'cards')[0].items[0];
  assert.equal(tile(dash, 'NBRD').status, 'issue');
  dash.setAcknowledgements(JSON.stringify({ acknowledgements: { [nbrd.key]: [{ by: 'Operator' }] } }));
  assert.equal(tile(dash, 'NBRD').status, 'done');
});

test('a meal shortage can be acknowledged', () => {
  const dash = dashboard();
  const sy = flight();
  sy.spml.preorderByCabin = { Y: { VGML: 1 } };
  dash.load(JSON.stringify({ sy }));
  assert.equal(tile(dash, 'MEAL_ORDER').status, 'issue');
  dash.acknowledged(blocks(dash, 'MEAL_ORDER', 'ack')[0].key, JSON.stringify({ acknowledgements: [{ by: 'Operator' }] }));
  assert.equal(tile(dash, 'MEAL_ORDER').value, 'ACK');
});

test('NEXTDAY INFO shows sending, a failure and a delivery', () => {
  const dash = dashboard();
  dash.load(JSON.stringify({ sy: flight() }));
  dash.nextDayStarted();
  assert.equal(tile(dash, 'NEXTDAY_INFO').value, 'SENDING');
  assert.equal(dash.nextDayFinished(JSON.stringify({ ok: false, emailError: 'down' })), 'Email: down');
  assert.equal(tile(dash, 'NEXTDAY_INFO').status, 'issue');
  dash.nextDayStarted();
  assert.equal(dash.nextDayFinished(JSON.stringify({ ok: true, sentAt: '2026-12-21T20:01:02Z' })), '');
  assert.deepEqual([tile(dash, 'NEXTDAY_INFO').status, tile(dash, 'NEXTDAY_INFO').value], ['done', '20:01:02']);
  const again = dashboard(view(dash).saved);
  again.load(JSON.stringify({ sy: flight() }));
  assert.equal(tile(again, 'NEXTDAY_INFO').status, 'done');
});

test('every tile opens, and a missing flight gives the reason', () => {
  const dash = dashboard();
  dash.load(JSON.stringify({ sy: flight() }));
  for (const key of [...view(dash).tiles.map((item) => item.key), 'WARNING', 'DUP_BAG', 'DUP_NAME', 'NBRD']) {
    assert.ok(blocks(dash, key).length > 0, key);
  }
  assert.equal(dash.load('{"error":"No SY"}'), 'error:No SY');
});

test('a server without the complete log shows no data, not a problem or a clear result', () => {
  const dash = dashboard(), sy = flight();
  Object.assign(sy, { logSource: 'sy-bnd', chdList: [], govAqq: {}, bnAudit: [] });
  sy.crewApis.steps[1] = { key: 'gdCheck', searched: true, source: 'local-client' };
  sy.spml.email = { found: false, source: 'local-client' };
  dash.load(JSON.stringify({ sy }));
  for (const key of ['GD_CHECK', 'CHD', 'GOV', 'WEBEDI', 'INF_TKT', 'MEAL_ORDER', 'NBRD', 'DUP_BAG', 'DUP_NAME', 'WCH']) assert.equal(tile(dash, key).status, 'pending', key);
  sy.logSource = 'eterm'; dash.load(JSON.stringify({ sy }));
  assert.equal(tile(dash, 'CHD').status, 'done');
});
