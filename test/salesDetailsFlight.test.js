'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { salesDetailRowsFromSourceValues } = require('../googleDrive');

test('sales detail rows read the flight from a Flight column', () => {
  const rows = salesDetailRowsFromSourceValues([
    ['DATE', 'EMD', 'FLIGHT', 'VALUE', 'TYPE'],
    ['2026-12-19', '7814563913285', 'MU 586', '$5,200.00', 'UPG'],
    ['2026-12-19', '7814563913283', '', '149', 'BAG'],
  ]);
  assert.deepStrictEqual(rows.map((row) => row.flightNo), ['MU586', '']);
});

test('sales detail rows find a flight number elsewhere in the row', () => {
  const [row] = salesDetailRowsFromSourceValues([
    ['DATE', 'EMD', 'VALUE', 'NOTE', 'TYPE'],
    ['2026-12-19', '7814563913286', '149', 'MU0578 extra bag', 'BAG'],
  ]);
  assert.strictEqual(row.flightNo, 'MU578');
});

test('filling the flight keeps the saved key, so old rows update in place', () => {
  const [before] = salesDetailRowsFromSourceValues([
    ['DATE', 'EMD', 'VALUE', 'TYPE'],
    ['2026-12-19', '7814563913287', '194', 'BAG'],
  ]);
  const [after] = salesDetailRowsFromSourceValues([
    ['DATE', 'EMD', 'FLIGHT', 'VALUE', 'TYPE'],
    ['2026-12-19', '7814563913287', 'MU586', '194', 'BAG'],
  ]);
  assert.strictEqual(after.flightNo, 'MU586');
  assert.strictEqual(after.key, before.key);
});
