const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');

const server = fs.readFileSync(path.join(__dirname, '..', 'index.js'), 'utf8').replace(/\r\n/g, '\n');

test('email preview rebuilds every CBS email title without sending', () => {
  const source = server.match(/function cbsEmailPreviewMessage[\s\S]*?\n}\n/)[0];
  const names = ['baggagePickupAtLaxEmail', 'baggageFuturePickupAtLaxEmail', 'rushToLaxInformationEmail', 'addressConfirmRequestEmail', 'baggagePickupDeliveryMethodConfirmationEmail', 'openBagAuthorizationPvgEmail', 'baggageInspectionExplanationEmail', 'baggagePickedUpByAnotherPassengerEmail', 'incorrectBaggagePickupEmail', 'signedOpenBagAuthorizationToPvgEmail'];
  const stubs = names.map((name) => `function ${name}(...args) { return { name:'${name}', args }; }`).join('\n');
  const preview = new Function(`${stubs}\n${source}\nreturn cbsEmailPreviewMessage;`)();
  const record = { worldTracerFileNumber:'LAXMU1' };
  assert.equal(preview('Pick-up Bags - available', record).name, 'baggagePickupAtLaxEmail');
  assert.deepEqual(preview('Pick-up Bags - future available', record, { availableDate:'2026-12-12' }).args, [record, '2026-12-12']);
  assert.deepEqual(preview('Baggage transfer status update - ETA', record, { estimatedArrivalTime:'2026-12-13' }).args, [record, 'LAXMU1', '2026-12-13']);
  assert.equal(preview('Reason: Baggage Picked Up by Another Passenger', record).name, 'baggagePickedUpByAnotherPassengerEmail');
  assert.equal(preview('Sent authorization form to passenger', record).name, 'openBagAuthorizationPvgEmail');
  assert.equal(preview('Sent Open Bag Authorization to PVG', record).name, 'signedOpenBagAuthorizationToPvgEmail');
  assert.equal(preview('Unknown', record), null);
  // Every on-hand resolution email title has a preview.
  const titles = [...server.match(/const resolutionTitle = \(\{([^}]*)\}\)/)[1].matchAll(/:'([^']+)'/g)].map((m) => m[1]);
  assert.ok(titles.length >= 10);
  for (const title of titles) assert.ok(preview(title, record), title);
});

test('email preview route is read-only and under the protected /cbs-* paths', () => {
  const route = server.match(/app\.get\('\/cbs-email-preview'[\s\S]*?\n}\);/)[0];
  assert.doesNotMatch(route, /sendCbsCaseEmail|resolveCbs|updateCbs/);
  assert.match(route, /emailShell/);
});
