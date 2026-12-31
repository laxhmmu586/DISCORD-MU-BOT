const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const Database = require('better-sqlite3');
const { createSender, readSheet, findDate, createStore, createMailReader, readSlot, register } = require('../bcu');

// A made-up sheet with the layout of the real one.
const pdf = fs.readFileSync(path.join(__dirname, 'fixtures/bcu-sample.pdf'));
const received = Date.parse('2026-12-30T15:00:00Z');
const mail = { subject: 'MU586 BCU 12-30-26', received };

test('reads the flight, the rows and the notes of the PDF', async () => {
  const sheet = await readSheet(pdf, mail);
  assert.deepEqual([sheet.flight, sheet.date, sheet.sector, sheet.registration, sheet.gate], ['MU586', '2026-12-30', 'PVG', 'B-2022', 'TBA']);
  assert.equal(sheet.pax, 'F : 01 J : 57 Y : 251 TRNSFR : 116 INTL : 38 OVN : 17');
  assert.equal(sheet.rows.length, 16);
  assert.deepEqual(sheet.rows.map(row => row.description).slice(3, 7), ['OVR NGT', 'BT INT', 'BT INT', 'BT DOM']);
  assert.deepEqual(sheet.rows[5], { key: 'BT INT#2', description: 'BT INT', type: 'AKE', uld: '', dest: 'PVG', count: null, note: 'OVR FLOW' });
  assert.deepEqual([sheet.rows[15].description, sheet.rows[15].note, sheet.rows[15].count], ['GATE ITEMS', '0 WCHR/ 02 STRL/ 02 CRST', 0]);
  assert.deepEqual([sheet.totalText, sheet.preparedBy], ["14 AKE'S", 'MARK Mc']);
  assert.deepEqual(sheet.notes, ['PRIO BAGS ON TOP PLEASE, THANKS', 'PLS LOAD MINIMUM 01 BAG IN ALL BAGGAGE CONTAINERS']);
});

test('dates: every way the subject is written, the turn of the year, and a date left from yesterday', async () => {
  for (const subject of ['MU586 BCU 12-28-26', 'MU586 28DEC - BCU', 'MU BCU 12-28-26', 'MU586 BCU 28DEC26']) assert.equal(findDate(subject, received), '2026-12-28');
  assert.equal(findDate('01-Jan', received), '2027-01-01');
  const next = await readSheet(pdf, { subject: 'MU586 BCU 12-31-26', received: received + 86400000 });
  assert.equal(next.date, '2026-12-31');
});

test('ticks and counts are kept through a corrected email, and the total follows', async () => {
  const store = createStore({ db: new Database(':memory:') }), sheet = await readSheet(pdf, mail);
  store.accept('a', received, mail.subject, sheet);
  const at = { date: '2026-12-30', flight: 'MU586' };
  store.mark({ ...at, key: 'BY#1', checked: true }, 'a@b.c');
  store.mark({ ...at, key: 'BY#1', count: 30 }, 'a@b.c');
  store.mark({ ...at, key: 'BJ#3', count: 12 }, 'a@b.c');
  assert.equal(store.mark({ ...at, key: 'BY#1', uld: '40148 mu' }, 'a@b.c').sheet.rows[0].uld, '40148MU');
  let view = store.mark({ ...at, key: 'BULK#1', count: 5 }, 'a@b.c');
  assert.equal(view.sheet.total, 47);
  assert.deepEqual([view.sheet.rows[0].checked, view.sheet.rows[0].count, view.sheet.rows[0].uld], [true, 30, '40148MU']);
  store.accept('b', received + 1000, mail.subject, { ...sheet, gate: '153', rows: sheet.rows.filter(row => row.key !== 'BJ#3') });
  view = store.view('', '');
  assert.equal(view.sheet.gate, '153');
  assert.equal(view.sheet.total, 47);
  assert.equal(view.sheet.rows.at(-1).note, 'Not in the latest email');
  assert.equal(store.mark({ ...at, key: 'BULK#1', count: null }, '').sheet.total, 42);
  for (const bad of [{ count: -1 }, { count: '3' }, { checked: 'yes' }, { uld: 'a/b' }, { uld: null }]) assert.throws(() => store.mark({ ...at, key: 'BY#1', ...bad }, ''), { status: 400 });
  assert.throws(() => store.mark({ ...at, key: 'XX#1', checked: true }, ''), { status: 409 });
});

test('containers are dragged to another place or kind, and stay there through a corrected email', async () => {
  const store = createStore({ db: new Database(':memory:') }), sheet = await readSheet(pdf, mail), at = { date: '2026-12-30', flight: 'MU586' };
  store.accept('a', received, mail.subject, sheet);
  const keys = (view, group) => view.sheet.rows.filter(row => row.group === group).map(row => row.key);
  let view = store.view('', '');
  assert.deepEqual(view.sheet.groups.map(group => group.title), ['BY', 'OVR NGT', 'BT INT', 'BT INT OVR FLOW', 'BT DOM', 'BJ']);
  assert.ok(!JSON.stringify(view.sheet.rows).includes('PAX'));
  store.mark({ ...at, key: 'BY#1', count: 30, uld: '40148MU' }, '');
  store.move({ ...at, key: 'BY#3', group: 'BY', before: 'BY#1' }, 'a@b.c');
  view = store.move({ ...at, key: 'BY#1', group: 'BJ', before: 'BJ#2' }, 'a@b.c');
  assert.deepEqual([keys(view, 'BY'), keys(view, 'BJ')], [['BY#3', 'BY#2'], ['BJ#1', 'BY#1', 'BJ#2', 'BJ#3']]);
  const moved = view.sheet.rows.find(row => row.key === 'BY#1');
  assert.deepEqual([moved.description, moved.count, moved.uld, view.sheet.total], ['BJ', 30, '40148MU', 30]);
  // The only one leaves: the kind stays, empty.
  view = store.move({ ...at, key: 'OVR NGT#1', group: 'BT INT', before: 'BT INT#1' }, '');
  assert.deepEqual([view.sheet.groups.length, keys(view, 'OVR NGT').length], [6, 0]);
  assert.deepEqual(view.sheet.rows.filter(row => row.group === 'BT INT').map(row => [row.description, row.note]), [['BT INT', ''], ['BT INT', '']]);
  assert.equal(view.sheet.rows.at(-1).key, sheet.rows.at(-1).key);
  // The next email has other passengers, one BY more and one BJ less.
  const rows = sheet.rows.filter(row => row.key !== 'BJ#3').map(row => ({ ...row, note: row.note.replace('38 PAX', '40 PAX') }));
  rows.splice(3, 0, { ...rows[0], key: 'BY#4' });
  store.accept('b', received + 1000, mail.subject, { ...sheet, rows });
  view = store.view('', '');
  assert.deepEqual([keys(view, 'BY'), keys(view, 'BJ'), keys(view, 'BT INT')], [['BY#3', 'BY#2', 'BY#4'], ['BJ#1', 'BY#1', 'BJ#2'], ['OVR NGT#1', 'BT INT#1']]);
  for (const bad of [{ key: 'XX#1', group: 'BY' }, { key: 'BY#1', group: 'XX' }, { key: 'BULK#1', group: 'BY' }]) assert.throws(() => store.move({ ...at, ...bad }, ''), { status: 409 });
  assert.throws(() => store.move(undefined, ''), { status: 409 });
});

test('rows are added above the kinds and deleted, also through a corrected email', async () => {
  const store = createStore({ db: new Database(':memory:') }), sheet = await readSheet(pdf, mail), at = { date: '2026-12-30', flight: 'MU586' };
  store.accept('a', received, mail.subject, sheet);
  const keys = (view, group) => view.sheet.rows.filter(row => row.group === group).map(row => row.key);
  const one = '+11111111-AAAA', two = '+22222222-BBBB', plain = store.view('', '').sheet;
  store.add({ ...at, key: one }, 'a@b.c');
  store.add({ ...at, key: one }, 'a@b.c');
  let view = store.add({ ...at, key: two }, 'a@b.c');
  assert.deepEqual([view.sheet.groups[0], keys(view, 'NEW')], [{ id: 'NEW', title: 'NEW' }, [one, two]]);
  assert.deepEqual([view.sheet.rows[0].type, view.sheet.rows[0].dest, parseInt(view.sheet.totalText)], ['AKE', 'PVG', parseInt(plain.totalText) + 2]);
  assert.equal(store.mark({ ...at, key: one, count: 9, uld: '40148MU' }, '').sheet.total, 9);
  store.move({ ...at, key: one, group: 'BY', before: 'BY#2' }, '');
  view = store.remove({ ...at, key: two }, '');
  assert.deepEqual([view.sheet.groups[0].id, keys(view, 'BY'), view.sheet.total], ['BY', ['BY#1', one, 'BY#2', 'BY#3'], 9]);
  assert.equal(view.sheet.rows[1].description, 'BY');
  // Deleted with what was filled in, also the only one of a kind; the undo brings it back to its place.
  store.mark({ ...at, key: 'BY#1', count: 30, checked: true }, '');
  store.remove({ ...at, key: 'OVR NGT#1' }, '');
  view = store.remove({ ...at, key: 'BY#1' }, '');
  assert.deepEqual([keys(view, 'BY'), keys(view, 'OVR NGT'), view.sheet.total], [[one, 'BY#2', 'BY#3'], [], 9]);
  assert.ok(view.sheet.groups.some(group => group.id === 'OVR NGT'));
  assert.equal(parseInt(view.sheet.totalText), parseInt(plain.totalText) - 1);
  store.accept('b', received + 1000, mail.subject, sheet);
  view = store.view('', '');
  assert.deepEqual([keys(view, 'BY'), view.sheet.total], [[one, 'BY#2', 'BY#3'], 9]);
  assert.throws(() => store.mark({ ...at, key: 'BY#1', count: 1 }, ''), { status: 409 });
  assert.throws(() => store.move({ ...at, key: 'BY#1', group: 'BJ' }, ''), { status: 409 });
  view = store.remove({ ...at, key: 'BY#1', undo: true }, '');
  assert.deepEqual([keys(view, 'BY'), view.sheet.total], [['BY#1', one, 'BY#2', 'BY#3'], 39]);
  store.add({ ...at, key: '+33333333-CCCC' }, '');
  assert.throws(() => store.move({ ...at, key: 'BY#2', group: 'NEW' }, ''), { status: 409 });
  assert.throws(() => store.remove({ ...at, key: 'BULK#1' }, ''), { status: 409 });
  for (const key of ['BY#9', '', undefined, '+x']) assert.throws(() => store.add({ ...at, key }, ''), { status: 400 });
  assert.throws(() => store.add({ date: '2026-01-01', flight: 'MU586', key: one }, ''), { status: 409 });
});

test('mail: reads each email once, only from LAXOPS, retries a failed download and tells of an unreadable PDF', async () => {
  const store = createStore({ db: new Database(':memory:') });
  const make = (id, subject, from = 'LAXHMXH <LAXHMXH@hallmark-aviation.com>') => ({ id, internalDate: String(received), payload: {
    headers: [{ name: 'From', value: from }, { name: 'Subject', value: subject }], parts: [{ filename: 'x.pdf', mimeType: 'application/pdf', body: { attachmentId: id } }] } });
  const mails = [make('fake', 'MU586 BCU 12-30-26', 'x <laxhmxh@hallmark-aviation.com.evil>'), make('good', 'MU586 BCU 12-30-26')];
  let query = '', downloads = 0, offline = true, content = pdf;
  const getClient = () => ({ userId: 'me', gmail: { users: { messages: {
    list: async ({ q }) => { query = q; return { data: { messages: mails.map(({ id }) => ({ id })) } }; },
    get: async ({ id }) => ({ data: mails.find(item => item.id === id) }),
    attachments: { get: async () => { downloads++; if (offline) throw Error('network'); return { data: { data: content.toString('base64url') } }; } }
  } } } });
  const reader = createMailReader({ store, getClient, log: { error() {} } });
  await assert.rejects(reader.poll(), /network/);
  assert.match(query, /from:\(laxhmxh@typeb\.swissport\.net OR laxhmxh@hallmark-aviation\.com\)/);
  offline = false;
  await reader.poll(); await reader.poll();
  assert.equal(downloads, 2);
  assert.equal(store.view('', '').sheet.date, '2026-12-30');
  assert.equal(store.known('fake'), false);
  content = Buffer.from('not a pdf');
  mails.unshift({ ...make('bad', 'MU586 BCU  12-31-26', 'LAXHMXH <LAXHMXH@typeb.swissport.net>'), internalDate: String(received + 1) });
  await reader.poll();
  assert.match(store.view('', '').warning, /12-31-26/);
});

test('the mailbox is read at 7, 14 and 21 in Los Angeles, once each, and again after a failure', async () => {
  assert.equal(readSlot(Date.parse('2026-12-30T14:59:00Z')), '2026-12-29 21');
  assert.equal(readSlot(Date.parse('2026-12-30T15:00:00Z')), '2026-12-30 07');
  assert.equal(readSlot(Date.parse('2026-07-01T21:30:00Z')), '2026-07-01 14');
  const store = createStore({ db: new Database(':memory:') });
  let time = Date.parse('2026-12-30T15:00:00Z'), lists = 0, fail = true;
  const getClient = () => ({ userId: 'me', gmail: { users: { messages: { list: async () => { lists++; if (fail) throw Error('network'); return { data: {} }; } } } } });
  const make = () => createMailReader({ store, getClient, now: () => time });
  await assert.rejects(make().readIfDue());
  fail = false;
  const reader = make();
  await reader.readIfDue(); await reader.readIfDue(); await make().readIfDue();
  assert.equal(lists, 2);
  time += 7 * 3600000;
  await reader.readIfDue();
  assert.equal(lists, 3);
  await reader.readNow(); await reader.readNow();
  assert.equal(lists, 4);
});

test('the finished sheet goes to Discord once as a picture, with what was filled in', async () => {
  const store = createStore({ db: new Database(':memory:') }), sent = [];
  store.accept('a', received, mail.subject, await readSheet(pdf, mail));
  store.mark({ date: '2026-12-30', flight: 'MU586', key: 'BY#1', checked: true, uld: '40148MU', count: 30 }, '');
  let down = true;
  const send = createSender({ store, channel: async () => ({ send: async message => { if (down) throw Error('discord'); sent.push(message); } }) });
  await assert.rejects(send('2026-12-30', 'MU586', 'a@b.c'), /discord/);
  assert.equal(store.view('', '').sheet.sent, null);
  down = false;
  await Promise.all([send('2026-12-30', 'MU586', 'a@b.c'), send('2026-12-30', 'MU586', 'a@b.c')]);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].content, '**BCU MU586 30DEC**');
  assert.equal(sent[0].files[0].name, 'BCU-MU586-30DEC.png');
  assert.equal(sent[0].files[0].attachment.subarray(1, 4).toString(), 'PNG');
  assert.ok(store.view('', '').sheet.sent);
  await assert.rejects(send('', '', ''), { status: 409 });
  const svg = require('../bcuImage').sheetSvg({ ...store.view('', '').sheet, gate: '<1&2>' });
  for (const text of ['40148MU', '30-Dec', 'PLS LOAD MINIMUM 01 BAG', '&#60;1&#38;2&#62;']) assert.ok(svg.includes(text), text);
});

test('the calls are behind the approved-device guard and open to an LBS iPhone', async () => {
  const { privateApi, lbsApi } = require('../desktopProtection');
  const routes = {};
  register({ get: (route, run) => { routes[route] = run; }, post: (route, run) => { routes[route] = run; } }, { store: createStore({ db: new Database(':memory:') }) });
  for (const route of Object.keys(routes)) assert.ok(privateApi(route) && lbsApi(route), route);
  let status = 200, body;
  const res = { set() {}, status(code) { status = code; return res; }, json(value) { body = value; } };
  await routes['/cbs-bcu']({ query: {} }, res);
  assert.deepEqual([status, body.sheet, body.list], [200, null, []]);
});
