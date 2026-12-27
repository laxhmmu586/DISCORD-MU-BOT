const test = require('node:test'), assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
process.env.CBS_SQLITE_PATH = ':memory:'; process.env.CBS_STORAGE = 'sqlite';
const storage = require('../cbsStorage'), drive = require('../googleDrive');
const read = (file) => fs.readFileSync(path.join(__dirname, '..', file), 'utf8').replace(/\r\n/g, '\n');
const server = read('index.js');
const cut = (from, end) => { const start = server.indexOf(from); assert.ok(start >= 0, from); return server.slice(start, server.indexOf(end, start) + end.length); };

test('delivery information is edited on the stored case, without a status change or an email', async () => {
  const s = storage.local(), headers = vm.runInNewContext(read('googleDrive.js').match(/const CBS_HEADERS = (\[[\s\S]*?\]);/)[1]);
  s.importBook(storage.book, [{ gid:1615438730, title:'Wrong', rows:[['Date', 'Status']] }, { gid:523026916, title:'Onhand', rows:[['Bag Tag']] }, { gid:0, title:'Cases', rows:[headers] }, { gid:944289437, title:'Rush', rows:[['File']] }]);
  const add = (caseType) => drive.appendCbsCase({ caseType, status:'Open', passengerName:'TEST', bagTag:'MU123456', submittedAt:'2026-12-20T18:00:00Z', ...(caseType === 'AHL' ? { deliveryPreference:'permanent', permanentAddress:'1 Old St', addressAvailable:'No' } : {}) });
  const ahl = await add('AHL'), dpr = await add('DPR');
  let handler; const sent = [];
  const context = vm.createContext({ console, app:{ post:(_path, fn) => { handler = fn; } }, PirDelivery:require('../public/public/pir-delivery'), updateCbsCase:drive.updateCbsCase, CbsEmailLog:require('../cbsEmailLog'), sendCbsCaseEmail:async (mail) => { sent.push(mail); }, logCbsCaseEmail:async (_result, entry) => { sent.push(entry); } });
  vm.runInContext(cut('function sanitizeCbsText(', '\n}') + cut('function buildCbsUpdateFields(', '\n}') + cut("app.post('/cbs-cases/:rowNumber/update'", '\n});'), context);
  const save = async (row, body) => { const res = { code:200, status(code) { this.code = code; return this; }, json(data) { this.body = data; return this; } }; await handler({ params:{ rowNumber:String(row.rowNumber) }, body:{ type:'delivery', updatedBy:'Lake', ...body } }, res); return res; };
  const stored = async (row) => (await drive.getCbsCases()).find((item) => item.rowNumber === row.rowNumber);

  assert.equal((await save(ahl, { deliveryPreference:'temporary', permanentAddress:'1 Old St', temporaryAddress:'Hotel, Las Vegas', temporaryAddressValidUntil:'2026-12-30' })).code, 200);
  let row = await stored(ahl);
  assert.deepEqual([row.deliveryPreference, row.permanentAddress, row.temporaryAddress, row.temporaryAddressValidUntil, row.status], ['temporary', '', 'Hotel, Las Vegas', '2026-12-30', 'Open']);
  const event = row.updateEvents.at(-1);
  assert.deepEqual([event.key, event.title, event.by], ['delivery', 'Delivery information updated', 'Lake']);
  assert.deepEqual(event.fields, [['Collection / delivery method', 'Delivery to a temporary address'], ['Temporary address', 'Hotel, Las Vegas'], ['Temporary address valid until', '2026-12-30']]);

  await save(ahl, { deliveryPreference:'pickup', temporaryAddress:'Hotel, Las Vegas' });
  row = await stored(ahl);
  assert.deepEqual([row.deliveryPreference, row.permanentAddress || '', row.temporaryAddress || '', row.temporaryAddressValidUntil || ''], ['pickup', '', '', '']);

  for (const [body, message] of [[{ deliveryPreference:'temporary' }, 'Temporary delivery address is required'], [{ deliveryPreference:'permanent' }, 'An address where you can receive baggage is required'], [{ permanentAddress:'1 Old St' }, 'Select a collection / delivery method'], [{ deliveryPreference:'drone' }, 'Invalid collection / delivery method']]) {
    const res = await save(ahl, body);
    assert.deepEqual([res.code, res.body.error], [400, message]);
  }
  assert.equal((await save(dpr, { deliveryPreference:'pickup', caseType:'AHL' })).code, 400);
  assert.equal((await save({ rowNumber:99 }, { deliveryPreference:'pickup' })).code, 404);
  assert.equal((await stored(ahl)).updateEvents.length, row.updateEvents.length);
  assert.deepEqual(sent, []);
  s.db.close();
});
