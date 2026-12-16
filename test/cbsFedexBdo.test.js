const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const read = (file) => fs.readFileSync(path.join(__dirname, '..', file), 'utf8').replace(/\r\n/g, '\n');
const server = read('index.js');
const page = read('public/public/cbs.html');
const context = vm.createContext({});
for (const name of ['sanitizeCbsText', 'buildCbsUpdateFields']) {
  vm.runInContext(server.match(new RegExp(`^( *)(?:async )?function ${name}\\([^]*?\\n\\1\\}`, 'm'))[0], context);
}
const shipping = (fields) => context.buildCbsUpdateFields({ type:'shipping', shippingTo:'LAX', ...fields });

test('FedEx needs a tracking number but no BDO', () => {
  const update = shipping({ shippingMethod:'FedEx Delivery', trackingNumber:'123' });
  assert.ok(update);
  assert.equal(new Map(update.updateEvent.fields).has('BDO'), false);
  assert.doesNotMatch(update.updateNote, /BDO/);
  assert.equal(shipping({ shippingMethod:'FedEx Delivery' }), null);
  // Desktop pages that have not updated yet still send one.
  assert.ok(shipping({ shippingMethod:'FedEx Delivery', trackingNumber:'123', bdo:'B1' }));
});

test('ADC and MBI still need a BDO', () => {
  for (const shippingMethod of ['ADC - All Day Courier', 'MBI DELIVERY']) {
    assert.equal(shipping({ shippingMethod }), null);
    assert.equal(new Map(shipping({ shippingMethod, bdo:'b1' }).updateEvent.fields).get('BDO'), 'B1');
  }
  assert.match(server, /if \(\['ADC - All Day Courier', 'MBI DELIVERY'\]\.includes\(shippingMethod\) && !bdo\)/);
});

test('FedEx saves without an address', () => {
  const update = context.buildCbsUpdateFields({ type:'shipping', shippingMethod:'FedEx Delivery', trackingNumber:'123' });
  assert.equal(new Map(update.updateEvent.fields).get('Ship To'), '');
});

test('both shipping forms hide the address and BDO fields for FedEx', () => {
  assert.equal(page.split("const showsAddress = ['ADC - All Day Courier', 'MBI DELIVERY'].includes(shippingMethod.value);").length, 3);
  assert.doesNotMatch(page, /showsAddress = \[[^\]]*FedEx/);
});
