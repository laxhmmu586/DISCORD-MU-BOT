const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
process.env.CBS_SQLITE_PATH = ':memory:';
process.env.CBS_STORAGE = 'sqlite';
const storage = require('../cbsStorage');
const drive = require('../googleDrive');

test('a saved send result comes back on its case without changing the case', async () => {
  const source = fs.readFileSync(path.join(__dirname, '../googleDrive.js'), 'utf8');
  const headers = vm.runInNewContext(source.match(/const CBS_HEADERS = (\[[\s\S]*?\]);/)[1]);
  storage.local().importBook(storage.book, [{ gid:0, title:'Cases', rows:[headers] }]);
  const created = await drive.appendCbsCase({ caseType:'AHL', status:'Open', passengerName:'TEST', bagTag:'MU123456', email:'passenger@example.com', submittedAt:new Date().toISOString() });
  const { record } = await drive.updateCbsCase(created.rowNumber, { status:'WorldTracer', updateEvent:{ key:'worldtracer', title:'Update WorldTracer', fields:[['File Number', 'LAXMU1']] } });
  const before = await drive.getCbsCases({ forceRefresh:true });
  const save = (title, eventAt, error) => drive.recordCbsCaseEmail({ rowNumber:record.rowNumber, submittedAt:record.submittedAt, eventAt, title, to:record.email, error });
  await Promise.all([save('Case Created Confirmation', record.submittedAt), save('WorldTracer File Number', record.updatedAt, 'Send failed')]);
  const after = await drive.getCbsCases({ forceRefresh:true });
  assert.deepEqual(after, before);
  const [row] = drive.attachCbsEmailLog(after);
  assert.deepEqual(row.emailLog.map((item) => [item.title, item.sent]), [['Case Created Confirmation', true], ['WorldTracer File Number', false]]);
  assert.equal(row.emailLog[1].eventAt, row.updateEvents.at(-1).at);
  storage.local().db.close();
});
