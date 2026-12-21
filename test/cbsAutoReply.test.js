const test = require('node:test');
const assert = require('node:assert/strict');
const Database = require('better-sqlite3');
const { notification, buildReply, eligible, createService } = require('../cbsAutoReply');
const MAILBOX = 'laxhmmu@gmail.com', PAX = 'passenger@example.com', TIME = Date.parse('2026-12-03T01:00:00Z');
function message(id, headers, extra = {}) {
  return { id, threadId: 'thread-1', internalDate: String(TIME + 1000), labelIds: ['INBOX'], payload: { headers: Object.entries(headers).map(([name, value]) => ({ name, value })) }, ...extra };
}
const original = () => message('original', { From: `noreply <${MAILBOX}>`, To: PAX, Subject: '[NO-REPLY] Baggage Case Update', 'Message-ID': '<original@mail.example>' }, { labelIds: ['SENT'] });
const incoming = (id = 'incoming', extra = {}) => message(id, { From: `Passenger <${PAX}>`, To: MAILBOX, Subject: 'Re: [NO-REPLY] Baggage Case Update', 'Message-ID': `<${id}@mail.example>`, 'In-Reply-To': '<original@mail.example>', ...extra });
function fixture(t, options = {}) {
  const db = options.db || new Database(':memory:');
  if (!options.db) t.after(() => db.close());
  let time = TIME, mails = [incoming()], pages = [], sendError, afterSend, splitThread = false;
  const sent = [], queries = [], log = { info() {}, error() {} };
  const gmail = { users: { getProfile: async () => ({ data: { emailAddress: MAILBOX } }), messages: {
    list: async request => { queries.push(request); if (request.q.startsWith('in:sent')) return { data: { messages: [{ id: 'original' }] } }; return pages.length ? { data: pages.shift() } : { data: { messages: mails.map(({ id }) => ({ id })) } }; },
    get: async request => ({ data: request.id === 'original' ? original() : mails.find(m => m.id === request.id) }),
    send: async request => { sent.push(request); if (afterSend) await afterSend(); if (sendError) throw sendError; return { data: { id: 'sent-' + sent.length } }; }
  }, threads: { get: async () => ({ data: { messages: [...(splitThread ? [] : [original()]), ...mails] } }) } } };
  const getClient = () => ({ gmail, userId: MAILBOX });
  const service = createService({ db, getClient, now: () => time, logger: log });
  return { db, service, sent, queries, getClient, log, split: () => splitThread = true, setTime: value => time = value, setMails: value => mails = value, setPages: value => pages = value, fail: value => sendError = value, afterSend: value => afterSend = value };
}

test('notification is bilingual, branded and explicit about unmonitored replies', () => {
  const { html, text } = notification();
  for (const phrase of ['无人工值守', '不会被查阅或处理', '官方客服渠道', 'not monitored', 'will not be read or processed', 'official customer service channels']) assert.ok(text.includes(phrase), phrase);
  assert.match(html, /ceair-email-logo\.png/); assert.match(html, /max-width:640px/); assert.match(html, /background:#f3f6fa/);
  assert.match(html, /<strong>此邮件由系统自动发送，请勿直接回复。<\/strong>/);
});

test('only verified replies to the actual sent LBS message qualify', () => {
  const thread = { messages: [original()] };
  assert.equal(eligible(incoming(), thread, MAILBOX, TIME).to, PAX);
  assert.equal(eligible(incoming(), thread, MAILBOX, TIME + 2000), null);
  assert.equal(eligible(incoming('id', { 'In-Reply-To': '<unrelated@example.com>' }), thread, MAILBOX, TIME), null);
  assert.equal(eligible(incoming('id', { From: 'stranger@example.com' }), thread, MAILBOX, TIME), null);
  const regular = original(); regular.payload.headers.find(h => h.name === 'Subject').value = 'Work email';
  assert.equal(eligible(incoming(), { messages: [regular] }, MAILBOX, TIME), null);
  const legacy = original(); legacy.payload.headers.find(h => h.name === 'Subject').value = '[DO NOT REPLY] China Eastern Baggage Case';
  assert.ok(eligible(incoming(), { messages: [legacy] }, MAILBOX, TIME));
});

test('automatic responses, bounce messages, mailing lists, own messages and spam never qualify', () => {
  for (const headers of [{ 'Auto-Submitted': 'auto-replied' }, { 'Auto-Submitted': 'auto-generated' }, { 'Return-Path': '<>' }, { Precedence: 'bulk' }, { 'List-Id': 'list@example.com' }, { 'X-Auto-Response-Suppress': 'All' }, { From: MAILBOX }, { From: 'mailer-daemon@example.com' }, { 'X-MUFC-Auto-Reply': 'lbs-v1' }]) {
    assert.equal(eligible(incoming('incoming', headers), { messages: [original()] }, MAILBOX, TIME), null);
  }
  for (const label of ['SENT', 'DRAFT', 'SPAM', 'TRASH']) assert.equal(eligible({ ...incoming(), labelIds: [label] }, { messages: [original()] }, MAILBOX, TIME), null);
});

test('MIME reply has threading, bilingual alternatives and loop protection without quoting passenger content', () => {
  const raw = buildReply({ mailbox: MAILBOX, to: PAX, subject: '[NO-REPLY] 您的行李', messageId: '<reply@example.com>', parentId: '<incoming@example.com>', references: ['<original@example.com>'] });
  assert.match(raw, /^From: noreply <laxhmmu@gmail.com>\r$/m);
  assert.match(raw, /Auto-Submitted: auto-replied/); assert.match(raw, /X-Auto-Response-Suppress: All/);
  assert.match(raw, /In-Reply-To: <incoming@example.com>/); assert.match(raw, /References: <original@example.com> <incoming@example.com>/);
  assert.match(raw, /Content-Type: text\/plain/); assert.match(raw, /Content-Type: text\/html/);
  assert.ok(raw.includes(Buffer.from(notification().text).toString('base64').slice(0, 76)));
});

test('new replies are sent once and remain deduplicated after restart', async t => {
  const f = fixture(t); await f.service.poll(); await f.service.poll();
  const restarted = createService({ db: f.db, getClient: f.getClient, now: () => TIME + 5000, logger: f.log }); await restarted.poll();
  assert.equal(f.sent.length, 1); assert.equal(f.sent[0].requestBody.threadId, 'thread-1');
  assert.equal(f.db.prepare('SELECT state FROM cbs_auto_replies').get().state, 'sent');
});

test('each new reply is acknowledged immediately, including in the same conversation', async t => {
  const f = fixture(t); await f.service.poll();
  f.setMails([incoming('second')]); await f.service.poll(); assert.equal(f.sent.length, 2);
  f.setMails([{ ...incoming('third'), threadId: 'thread-2' }]); await f.service.poll(); assert.equal(f.sent.length, 3);
  await f.service.poll(); assert.equal(f.sent.length, 3);
  f.setTime(TIME + 86400001); f.setMails([incoming('fourth')]); await f.service.poll(); assert.equal(f.sent.length, 4);
});

test('a human reply directly to an automated acknowledgement also qualifies', () => {
  const acknowledgement = original();
  acknowledgement.payload.headers.push({ name: 'X-MUFC-Auto-Reply', value: 'lbs-v1' });
  assert.equal(eligible(incoming(), { messages: [acknowledgement] }, MAILBOX, TIME).to, PAX);
});

test('first activation skips old mail and does not change read state or delete messages', async t => {
  const f = fixture(t); f.setMails([{ ...incoming(), internalDate: String(TIME - 1) }]); await f.service.poll();
  assert.equal(f.sent.length, 0); assert.ok(f.queries[0].q.includes('-in:spam'));
});

test('edited subjects and split Gmail threads are verified through the original Message-ID', async t => {
  const f = fixture(t); f.split(); f.setMails([incoming('changed', { Subject: 'Re: Please assist with my baggage' })]);
  await f.service.poll(); await f.service.poll();
  assert.equal(f.sent.length, 1);
  assert.ok(f.queries.some(q => q.q === 'in:sent rfc822msgid:original@mail.example'));
  assert.equal(f.sent[0].requestBody.threadId, undefined);
  const raw = Buffer.from(f.sent[0].requestBody.raw, 'base64url').toString();
  const title = raw.match(/^Subject: ([\s\S]*?)\r\nMessage-ID:/m)[1].replace(/=\?UTF-8\?B\?([^?]+)\?=/g, (_,v) => Buffer.from(v,'base64').toString()).replace(/\r\n /g,'');
  assert.equal(title, 'Re: [NO-REPLY] Please assist with my baggage');
});

test('all result pages are processed and overlapping polls do not duplicate sends', async t => {
  const f = fixture(t); f.setMails([incoming('a'), incoming('b')]);
  f.setPages([{ messages: [{ id: 'a' }], nextPageToken: 'page2' }, { messages: [{ id: 'b' }] }]);
  let release, entered; const sending = new Promise(r => entered = r);
  f.afterSend(() => { f.afterSend(null); entered(); return new Promise(r => release = r); });
  const first = f.service.poll(); await sending; await f.service.poll(); release(); await first;
  assert.equal(f.queries.length, 2); assert.equal(f.queries[1].pageToken, 'page2'); assert.equal(f.sent.length, 2);
});

test('ambiguous delivery is not resent, including after service restart', async t => {
  const f = fixture(t); f.fail(new Error('network timeout')); await assert.rejects(f.service.poll());
  f.fail(null); await createService({ db: f.db, getClient: f.getClient, now: () => TIME, logger: f.log }).poll();
  assert.equal(f.sent.length, 1); assert.equal(f.db.prepare('SELECT state FROM cbs_auto_replies').get().state, 'uncertain');
});

test('explicit Gmail rejection can retry without losing the polling cursor', async t => {
  const f = fixture(t); f.fail(Object.assign(new Error('rate limit'), { code: 429 }));
  await assert.rejects(f.service.poll()); assert.equal(f.db.prepare("SELECT value FROM cbs_auto_reply_state WHERE key='cursor'").get().value, TIME);
  f.fail(null); await f.service.poll(); assert.equal(f.sent.length, 2);
  assert.equal(f.db.prepare('SELECT state FROM cbs_auto_replies').get().state, 'sent');
});
