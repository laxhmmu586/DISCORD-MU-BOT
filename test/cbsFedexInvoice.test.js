const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const read = (file) => fs.readFileSync(path.join(__dirname, '..', file), 'utf8').replace(/\r\n/g, '\n');
const drive = read('googleDrive.js'), server = read('index.js');
const functionSource = (source, name) => {
  const start = source.search(new RegExp(`(?:async )?function ${name}\\(`));
  assert.ok(start >= 0, name);
  return source.slice(start, source.indexOf('\n}', start) + 2);
};
const shippingEvent = (method) => ({ key:'shipping', title:'Shipping', status:'Shipping', at:'2026-12-01T18:00:00.000Z', by:'Staff', fields:[['Shipping Method', method], ['Tracking Number', '123456789012'], ['BDO', '0000']] });
const closedEvent = { key:'closed', title:'Case Closed', status:'Closed - Shipping', at:'2026-12-01T18:00:00.000Z', by:'Staff', fields:[['Comment', 'shipped']] };

function storage(events) {
  let history = JSON.stringify(events);
  const text = (value, max) => String(value || '').trim().slice(0, max);
  const context = vm.createContext({
    sanitizeSheetText:text, sanitizeSheetMultilineText:text,
    cbsRecordMatchesId:(row, id) => String(row.rowNumber) === String(id),
    cbsValuesFromRecord:(row) => [row.updateHistory],
    getCbsSheetTitle:async () => 'Cases', escapeSheetTitle:(value) => value, CBS_SHEET_ID:'test', cbsSheetCache:{ loadedAt:1 },
    sheets:{ spreadsheets:{ values:{ update:async (request) => { history = request.requestBody.values[0][0]; } } } },
    getCbsCases:async () => [{ rowNumber:31, caseType:'AHL', status:'Closed - Shipping', updateHistory:history }]
  });
  for (const name of ['sanitizeCbsUpdateEvent', 'parseCbsUpdateHistory', 'stringifyCbsUpdateHistory', 'cbsEventsFromUpdateNote', 'updateCbsShippingInvoice']) vm.runInContext(functionSource(drive, name), context);
  return { save:(...args) => context.updateCbsShippingInvoice(...args), events:() => JSON.parse(history) };
}

test('an invoice is added, changed and cleared on a closed FedEx shipment without touching anything else', async () => {
  const saved = storage([shippingEvent('FedEx Delivery'), closedEvent]);
  const result = await saved.save(31, { invoiceNumber:'INV-1', price:'125.50' });
  assert.equal(result.record.status, 'Closed - Shipping');
  let [shipping, closed] = saved.events();
  assert.equal(saved.events().length, 2);
  assert.equal(closed.key, 'closed');
  assert.equal(shipping.at, '2026-12-01T18:00:00.000Z');
  assert.equal(shipping.by, 'Staff');
  assert.deepEqual(shipping.fields.slice(-2), [['Invoice Number', 'INV-1'], ['Price', '125.50']]);
  await saved.save(31, { invoiceNumber:'INV-2', price:'' });
  [shipping] = saved.events();
  assert.deepEqual(shipping.fields.filter(([key]) => ['Invoice Number', 'Price'].includes(key)), [['Invoice Number', 'INV-2']]);
});

test('only a saved FedEx shipment has an invoice', async () => {
  const saved = storage([shippingEvent('MBI DELIVERY'), closedEvent]);
  assert.equal((await saved.save(31, { invoiceNumber:'INV-1' })).notFedex, true);
  assert.equal((await storage([closedEvent]).save(31, {})).notFedex, true);
  assert.equal((await saved.save(99, {})).notFound, true);
  assert.equal(saved.events()[0].fields.length, 3);
});

test('prices are stored as plain amounts and anything else is refused', () => {
  const context = vm.createContext({});
  for (const name of ['sanitizeCbsText', 'cbsInvoicePrice']) vm.runInContext(functionSource(server, name), context);
  assert.equal(context.cbsInvoicePrice('$1,234.5'), '1234.50');
  assert.equal(context.cbsInvoicePrice(' '), '');
  assert.equal(context.cbsInvoicePrice('0'), '0.00');
  for (const bad of ['abc', '1.234', '-5', '1e3']) assert.equal(context.cbsInvoicePrice(bad), null);
});

test('the invoice update answers before any passenger email code', () => {
  const route = server.slice(server.indexOf("app.post('/cbs-cases/:rowNumber/update'"));
  assert.ok(route.indexOf("'shipping_invoice'") < route.indexOf('buildCbsUpdateFields'));
  assert.ok(route.indexOf('return res.json(invoice)') < route.indexOf('sendCbsCaseEmail'));
});

test('the website, the app page and the Desktop hotfix carry the same Shipment changes', () => {
  for (const [, to] of require('../scripts/desktop-3.0.0/hotfix/cbs-fedex-invoice.cjs')) {
    for (const file of ['public/public/cbs.html', 'mobile/pages/cbs.html']) assert.ok(read(file).includes(to), file);
  }
});

test('the website, the app page and the Desktop hotfix carry the same sidebar photo', () => {
  for (const [, to] of require('../scripts/desktop-3.0.0/hotfix/cbs-sidebar-photo.cjs')) {
    for (const file of ['public/public/cbs.html', 'mobile/pages/cbs.html']) assert.ok(read(file).includes(to), file);
  }
});
