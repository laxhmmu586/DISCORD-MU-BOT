const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync(require.resolve('../googleDrive'), 'utf8');
function harness(userId = 'laxhmmu@gmail.com') {
  const sent = [];
  const context = vm.createContext({
    Buffer, process: { env: {} }, require: require('node:module').createRequire(require.resolve('../googleDrive')),
    getNextDayInfoGmailClient: () => ({ userId, gmail: { users: { messages: {
      send: async request => { sent.push(Buffer.from(request.requestBody.raw, 'base64url').toString()); return { data: { id: 'mock-only' } }; }
    } } } })
  });
  vm.runInContext(source.match(/^const CBS_REPLY_EXPECTED_TEMPLATES = [^]*?^\]\);/m)[0], context);
  for (const name of ['base64UrlEncode', 'encodeEmailHeader', 'cbsBase64Lines', 'cbsAttachmentPart', 'cbsAutomatedEmailHeaders', 'buildRawCbsEmail', 'buildRawPlainEmail', 'buildRawHtmlEmail', 'sendCbsCaseEmail', 'sendWrongBaggageCaseEmail', 'sendMisconnectionAssistanceEmail']) {
    const fn = source.match(new RegExp(`^(?:async )?function ${name}\\([^]*?^}`, 'm'));
    assert.ok(fn, name);
    vm.runInContext(fn[0], context);
  }
  return { context, sent };
}

function subject(raw) {
  return raw.match(/^Subject: (.*)$/m)[1].trim().replace(/=\?UTF-8\?B\?([^?]+)\?=(?: )?/g, (_, value) => Buffer.from(value, 'base64').toString());
}

test('LBS receipt and updates use noreply and one subject prefix, preserving attachments', async () => {
  for (const userId of ['me', 'laxhmmu@gmail.com']) {
    const { context, sent } = harness(userId);
    for (const title of ['Your Baggage Is Ready for Pick-Up', '您的行李已可领取', '[NO-REPLY] Update', '[DO NOT REPLY] China Eastern Baggage Case']) {
      await context.sendCbsCaseEmail({ passengerEmail: 'passenger@example.com', subject: title, html: '<p>Keep instructions</p>', text: 'Keep instructions', pdfBuffer: Buffer.from('PDF fixture'), filename: 'report.pdf', attachments: [{ filename: 'photo.jpg', mimeType: 'image/jpeg', contentBase64: Buffer.from('photo fixture').toString('base64') }] });
      const raw = sent.at(-1);
      assert.match(raw, /^From: noreply <laxhmmu@gmail.com>\r$/m);
      assert.equal(subject(raw), '[NO-REPLY] ' + title.replace(/^\[(?:NO-REPLY|DO NOT REPLY)\] /, ''));
      assert.match(raw, /filename="report.pdf"/);
      assert.match(raw, /filename="photo.jpg"/);
      assert.ok(raw.includes(Buffer.from('PDF fixture').toString('base64')));
      assert.ok(raw.includes(Buffer.from('Keep instructions').toString('base64')));
    }
  }
});

test('emails that ask the passenger to write back are never marked no-reply', async () => {
  const { context, sent } = harness();
  for (const template of ['addressConfirmRequestEmail', 'baggagePickupDeliveryMethodConfirmationEmail', 'openBagAuthorizationPvgEmail', 'fedexShippingUpdateEmail', 'airportPickupClosureEmail', 'incorrectBaggagePickupEmail']) {
    await context.sendCbsCaseEmail({ passengerEmail: 'passenger@example.com', subject: 'Please confirm', html: '<p>Hi</p>', text: 'Hi', emailContext: { template } });
    assert.equal(subject(sent.at(-1)), 'Please confirm');
    assert.doesNotMatch(sent.at(-1), /^From:/m);
  }
  for (const name of ['sendWrongBaggageCaseEmail', 'sendMisconnectionAssistanceEmail']) {
    for (const language of ['en', 'zh']) {
      await context[name]({ passengerEmail: 'passenger@example.com', language });
      assert.doesNotMatch(subject(sent.at(-1)), /NO-REPLY/);
    }
  }
});

test('the server starts the auto reply', () => {
  const server = fs.readFileSync(require.resolve('../index.js'), 'utf8');
  assert.match(server, /cbsAutoReply'\)\.createService/);
  assert.match(server, /cbsAutoReply\.start\(\)/);
});

test('shared mail builders preserve unrelated mail headers', () => {
  const { context } = harness();
  for (const name of ['buildRawPlainEmail', 'buildRawCbsEmail', 'buildRawHtmlEmail']) {
    const raw = context[name]({ to: 'staff@example.com', subject: 'Operations', html: '<p>Operations</p>', text: 'Operations' });
    assert.equal(subject(raw), 'Operations');
    assert.doesNotMatch(raw, /^From:/m);
  }
});
