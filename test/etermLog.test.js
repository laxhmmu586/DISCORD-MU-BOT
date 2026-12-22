'use strict';
const test = require('node:test'), assert = require('node:assert/strict'), fs = require('node:fs');
const { EtermLog, MailChecks } = require('../etermLog');
const { parseEtermLog, fscRate } = require('../etermLogParse');
const { FILE_BOUNDARY, sections } = require('../flightContext');
const NOW = Date.parse('2026-12-21T20:00:00Z'), DATE = '21DEC26';
const file = (id, version = 1, more) => ({ id, name: id + '.log', modifiedTime: new Date(NOW - 1000 * version).toISOString(), size: 10, md5Checksum: 'v' + version, ...more });

function setup(files) {
  const state = { files, reads: [], parsed: [], changes: 0, now: NOW, op: 'SYBND' };
  state.log = new EtermLog({
    source: { list: async () => { if (state.fail) throw Error('File not found'); return state.files; }, read: async id => { state.reads.push(id); return 'text ' + id; } },
    operationalLog: () => state.op, onChange: () => { state.changes++; }, now: () => state.now,
    parse: async input => { state.parsed.push(input); return { flights: { MU586: { sy: { flightNo: 'MU586' }, crew: [] } }, sections: 'SY+BND' }; },
  });
  return state;
}
test('reads recent .log files once, adds published SY/BND last and re-reads only changed files', async () => {
  const s = setup([file('b'), file('a'), file('note', 1, { name: 'note.txt' }), file('old', 1, { modifiedTime: '2026-12-01T00:00:00Z' })]);
  assert.equal((await s.log.get('MU586', DATE)).sy.flightNo, 'MU586');
  assert.deepEqual(s.reads, ['a', 'b']);
  assert.equal(s.parsed[0].log, ['text a', 'text b', 'SYBND'].join(FILE_BOUNDARY));
  await s.log.get('MU586', DATE); assert.equal(s.reads.length, 2, 'within the interval nothing is fetched');
  s.now += 31000; await s.log.get('MU586', DATE); await s.log.pending;
  assert.deepEqual([s.reads.length, s.parsed.length, s.changes], [2, 1, 1]);
  s.files[0] = file('b', 2); s.now += 31000; await s.log.get('MU586', DATE); await s.log.pending;
  assert.deepEqual(s.reads, ['a', 'b', 'b']);
});
test('answers are copies, only for today, and an unreachable folder means no answer', async () => {
  const s = setup([file('a')]);
  (await s.log.get('MU586', DATE)).sy.flightNo = 'changed';
  assert.equal((await s.log.get('MU586', DATE)).sy.flightNo, 'MU586');
  assert.equal(await s.log.get('MU586', '20DEC26'), null);
  assert.equal(await s.log.get('MU578', DATE), null);
  s.now += 86400000; assert.equal(s.log.peek('MU586', '22DEC26'), null);
  const broken = setup([file('a')]); broken.fail = true;
  assert.equal(await broken.log.get('MU586', DATE), null);
});
test('the worker returns the same as the parser and never hands out crew passports', async () => {
  const log = ['2026 Dec 21, Monday 09:00:00', '>SY:MU586/21DEC26', ' SY:MU586/21DEC26/LAX B7349 777 GTD/207 BDT1045 SD1130 ED1130'].join('\n');
  const direct = parseEtermLog({ log, date: DATE });
  const live = new EtermLog({ source: { list: async () => [file('a')], read: async () => log }, now: () => NOW });
  await live.refresh();
  assert.equal(live.error, '');
  assert.deepEqual(live.current.flights, JSON.parse(JSON.stringify(direct)));
  for (const flight of Object.values(direct)) assert.equal(flight.sy.crewApis?.gdCheckQuery, undefined);
});
test('FSC takes the newest rate of exactly this flight date', () => {
  const fsc = (time, day, rate) => `2026 Dec 21, Monday ${time}\n>XS FSC 1/CNY/USD/LAX/${day}\nFSC 1/CNY/USD/LAX/${day}\nRATE BSR 1 CNY = ${rate} USD\n`;
  assert.equal(fscRate(sections(fsc('09:00:00', '21DEC26', '0.14') + fsc('10:00:00', '21DEC26', '0.15') + fsc('11:00:00', '20DEC26', '0.99')), DATE), '0.15');
});
test('mail checks run in the background: no mail is pending, a wrong GD is a problem', async () => {
  let gd = { found: false, complete: false, reason: 'none' }, now = NOW, changes = 0;
  const mail = new MailChecks({ getGdCheckEmail: async () => gd, getLatestMealOrderEmail: async () => ({ found: true, cabinCounts: { F: 1 }, userId: 'x@y' }), onChange: () => { changes++; }, now: () => now });
  const sy = () => ({ flightNo: 'MU586', flightDate: DATE, crewApis: { steps: [{ key: 'gdCheck' }] } }), crew = [{ no: 1, passport: 'E1' }];
  const run = async () => { const flight = sy(), spml = {}; mail.apply(flight, crew, spml); await mail.get(flight, crew).pending; const after = sy(); mail.apply(after, crew, spml); return { first: flight.crewApis.steps[0], step: after.crewApis.steps[0], meal: spml.email }; };
  let result = await run();
  assert.deepEqual([result.first.searched, result.step.searched, result.step.complete, result.meal.found, result.meal.userId], [false, false, false, true, undefined]);
  gd = { found: true, complete: false, reason: 'Passport missing' }; now += 61000; result = await run();
  assert.deepEqual([result.step.searched, result.step.complete, result.step.reason], [true, false, 'Passport missing']);
  gd = { found: true, complete: true, sentAt: '2026-12-21T17:05:06Z' }; now += 61000; result = await run();
  assert.deepEqual([result.step.complete, result.step.time], [true, '17:05:06']);
  assert.equal(changes, 3);
});
test('search uses the complete log and marks answers made from SY/BND only', () => {
  const index = fs.readFileSync(require.resolve('../index.js'), 'utf8');
  assert.match(index, /eterm = await etermLog\.get\(selectedFlight, selectedDate\)/);
  assert.match(index, /syInfo\.logSource = eterm \? 'eterm' : 'sy-bnd'/);
});
test('the review account gets no document numbers', () => {
  const { withoutDocuments } = require('../etermLog');
  const shown = withoutDocuments({ seats: [{ bn: '001', passportNo: 'E1234567', ticketNo: '7811234567890', infantTicketNo: '' }, { bn: '002', ticketNo: '7811234567890', tkReason: 'Adult ticket 7811234567890 is present' }], passport: 'E7654321', reservationTicketed: ['', '1'], gate: '207' });
  assert.doesNotMatch(JSON.stringify(shown), /1234567|7654321/);
  // Empty fields keep the demo warnings (NO TICKET); sentences keep their wording.
  assert.deepEqual([shown.seats[0].ticketNo, shown.seats[1].ticketNo], ['', '']);
  // Passports become stand-ins: two passengers with one name can still be told apart.
  assert.match(shown.seats[0].passportNo, /^•••[0-9A-F]{6}$/);
  assert.match(shown.passport, /^•••[0-9A-F]{6}$/);
  assert.match(shown.seats[1].tkReason, /^Adult ticket •••[0-9A-F]{6} is present$/);
  assert.deepEqual([shown.reservationTicketed, shown.gate], [['', '1'], '207']);
  const index = fs.readFileSync(require.resolve('../index.js'), 'utf8');
  assert.equal(index.match(/flightAnswer\(req,/g).length, 4);
});
test('SY and BND of the Drive log fill the day store, come back after a cleanup and never replace a newer one', async () => {
  const Database = require('better-sqlite3'), { FlightDayStore, latestSections } = require('../flightDayStore');
  const at = time => `2026 December 21, Monday, ${time}\n`;
  const sy = (time, gate) => `${at(time)}>SY\n SY: MU586/21DEC26 LAX/0 OP\n 777/77L/B7349 GTD/${gate} BDT1045 SD1130 ED1130\n *LAXPVG R\n`;
  const bnd = `${at('08:00:00')}>BND\n BND: MU586/21DEC26\n BOARDING NUMBER RANGE: 1 -- 300\n`;
  const drive = sy('07:30:00', '????') + sy('08:10:00', '207') + bnd + `${at('08:20:00')}>PR\n PR: MU586/21DEC26\n SECRET\n`;
  const picked = latestSections(drive, DATE, NOW);
  assert.match(picked, /GTD\/207/); assert.doesNotMatch(picked, /\?\?\?\?|SECRET/);
  const db = new Database(':memory:'), store = new FlightDayStore({ db, now: () => NOW });
  let now = NOW, updates = 0;
  const log = new EtermLog({ now: () => now, operationalLog: () => store.log(), interval: 30000,
    source: { list: async () => [{ id: '1', name: 'Flight Control.log', modifiedTime: new Date(NOW).toISOString(), size: 9 }], read: async () => drive },
    parse: async input => ({ flights: {}, sections: latestSections(input.log, input.date, input.now) }),
    onSections: text => { if (store.ingest(text).changes) updates++; } });
  await log.touch(1000);
  assert.deepEqual([store.snapshot().flights.length, store.snapshot().flights[0].gate, updates], [1, '207', 1]);
  now += 31000; await log.touch(1000); assert.equal(updates, 1);
  store.ingest(sy('08:30:00', '209'));
  now += 31000; await log.touch(1000); assert.deepEqual([store.snapshot().flights[0].gate, updates], ['209', 1]);
  db.exec('DELETE FROM flight_day_sections');
  now += 31000; await log.touch(1000); assert.equal(store.snapshot().flights.length, 1); assert.equal(updates, 2);
  db.close();
});
