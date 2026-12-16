const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const Database = require('better-sqlite3');
const log = require('../cbsEmailLog');

const server = fs.readFileSync(path.join(__dirname, '..', 'index.js'), 'utf8').replace(/\r\n/g, '\n');
const row = { rowNumber:5, submittedAt:'2026-12-14T20:00:00.000Z' };

test('send results are attached to their own case only', () => {
  const db = new Database(':memory:');
  assert.deepEqual(log.attach(db, [row]), [row]);
  log.record(db, { ...row, title:'WorldTracer File Number', eventAt:'2026-12-14T23:17:00.000Z', to:'passenger@example.com', by:'Agent' });
  log.record(db, { ...row, title:'Requested Bags', eventAt:'2026-12-15T23:17:00.000Z', to:'bad', by:'Agent', error:'Invalid address' });
  const [same, reused, other] = log.attach(db, [row, { ...row, submittedAt:'2028-01-01T00:00:00.000Z' }, { ...row, rowNumber:6 }]);
  assert.deepEqual(same.emailLog.map((item) => [item.title, item.sent, item.error]), [['WorldTracer File Number', true, ''], ['Requested Bags', false, 'Invalid address']]);
  assert.equal(reused.emailLog, undefined);
  assert.equal(other.emailLog, undefined);
});

test('entries without a case or title are ignored, and old ones expire with the cases', () => {
  const db = new Database(':memory:');
  assert.equal(log.record(db, { title:'Requested Bags' }), false);
  assert.equal(log.record(db, { ...row, title:'' }), false);
  log.record(db, { ...row, title:'Requested Bags' }, new Date('2024-01-01T00:00:00Z'));
  log.record(db, { ...row, title:'Lost Baggage - Case Closed' }, new Date('2026-12-16T00:00:00Z'));
  assert.deepEqual(log.attach(db, [row])[0].emailLog.map((item) => item.title), ['Lost Baggage - Case Closed']);
});

test('every automatic email has a title and a preview', () => {
  const source = server.match(/function cbsEmailPreviewMessage[\s\S]*?\n}\n/)[0];
  const methods = ['ADC - All Day Courier', 'MBI DELIVERY', 'FedEx Delivery', 'Pick Up at Airport', 'Passenger Pay for Shipping'];
  const titles = [log.CREATED_TITLE, ...['worldtracer', 'requested_bags', 'lost'].map((key) => log.titleFor({ key })), ...methods.map((method) => log.titleFor({ key:'shipping', fields:[['Shipping Method', method]] }))];
  assert.equal(new Set(titles.filter(Boolean)).size, 9);
  for (const title of titles) assert.ok(source.includes(`case '${title}'`), title);
  assert.equal(log.titleFor({ key:'upcoming_rush' }), '');
  assert.equal(log.titleFor({ key:'email', title:'Pick up Wrong bags' }), 'Pick up Wrong bags');
});
