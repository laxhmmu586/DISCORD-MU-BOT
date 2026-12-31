const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const read = (...parts) => fs.readFileSync(path.join(__dirname, '..', ...parts), 'utf8');
const server = read('index.js');
const source = server.match(/const CBS_BAG_TAG_AIRLINES = [\s\S]*?\}\);/)[0];
const normalize = server.match(/function normalizeRecordCheckBagTag[\s\S]*?\n\}/)[0];
const context = vm.createContext({});
vm.runInContext(`${source}\n${normalize}\nthis.list = { ...CBS_BAG_TAG_AIRLINES }; this.normalize = normalizeRecordCheckBagTag;`, context);

test('a 10-digit bag tag becomes the airline and the last six digits', () => {
  for (const [digits, tag] of [['3781123456', 'MU123456'], ['5006123456', 'DL123456'], ['0999123456', 'CA123456'], ['0838123456', 'WS123456']]) {
    assert.equal(context.normalize(digits).display, tag);
  }
});

test('the app and the server know the same airlines', () => {
  const swift = read('mobile', 'ios', 'App', 'App', 'NativeLabelScan.swift').match(/let airlines: \[String: String\] = \[([\s\S]*?)\n {4}\]/)[1];
  const app = Object.fromEntries([...swift.matchAll(/"(\d{3})": "([A-Z0-9]{2})"/g)].map((m) => [m[1], m[2]]));
  assert.deepEqual(app, { ...context.list });
});
