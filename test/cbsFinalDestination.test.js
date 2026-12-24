const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { emailShell } = require('../cbsReport');
const { EDITS } = require('../scripts/desktop-3.0.0/hotfix.cjs');

const server = fs.readFileSync(path.join(__dirname, '../index.js'), 'utf8').replace(/\r\n/g, '\n');
const source = (text, name, end) => { const start = text.indexOf(`function ${name}(`); assert.ok(start >= 0, name); return text.slice(start, text.indexOf(end, start) + end.length); };
const context = vm.createContext({ sanitizeCbsText:(value) => String(value || '') });
for (const name of ['cbsEmailIsChinese', 'cbsPlainTextEmailHtml', 'finalDestinationReportEmail', 'buildCbsUpdateFields']) vm.runInContext(source(server, name, '\n}\n'), context);

test('Final Destination make Report closes the case', () => {
  const fields = context.buildCbsUpdateFields({ type:'final_destination' });
  assert.match(fields.status, /close/i);
  assert.equal(fields.updateEvent.key, 'final_destination');
  assert.equal(fields.followUpEvent.key, 'closed');
});

test('the email uses the shared layout in both languages', () => {
  for (const [language, title, keep] of [['zh', '关于您的行李事故申报', '请您妥善保管行李牌'], ['en', 'Regarding Your Baggage Report', 'Please retain your baggage tags']]) {
    const message = context.finalDestinationReportEmail({ language, passengerName:'SAMPLE', destinationOnBags:'LAS' });
    const html = emailShell({ ...message, record:message.emailContext });
    assert.ok(html.includes(title));
    assert.doesNotMatch(html, /LAS</);
    assert.match(html, new RegExp(`background:#faf6eb[^>]*>${keep}`));
  }
});

test('the desktop page lists the stage and recognises its events', () => {
  let page = fs.readFileSync(path.join(__dirname, '../mobile/pages/cbs.html'), 'utf8').replace(/\r\n/g, '\n');
  for (const [from, to] of EDITS['cbs.html'].filter(([, to]) => /final_destination/.test(to))) {
    assert.equal(page.split(from).length, 2, from);
    page = page.replace(from, () => to);
  }
  const ui = vm.createContext({});
  vm.runInContext(source(page, 'trackingKeyFromText', '\n    }\n'), ui);
  assert.equal(ui.trackingKeyFromText('final_destination'), 'final_destination');
  assert.equal(ui.trackingKeyFromText('FINAL DESTINATION MAKE REPORT'), 'final_destination');
  assert.equal(ui.trackingKeyFromText('Closed - Lost'), 'closed');
  ui.inferCaseType = (row) => row.type; ui.isClosedCase = () => true;
  vm.runInContext(source(page, 'orderedCaseProgressEvents', '\n    }\n'), ui);
  const events = ['create', 'final_destination', 'closed'].map((key, i) => ({ key, title:key, at:`2026-01-0${i + 1}` }));
  assert.equal(ui.orderedCaseProgressEvents({ type:'DPR' }, events).map((event) => event.key).join(), 'create,final_destination,closed');
});
