'use strict';
const crypto = require('node:crypto');
const { emailShell } = require('./cbsReport');
const METADATA = ['From', 'To', 'Cc', 'Subject', 'Message-ID', 'In-Reply-To', 'References', 'Auto-Submitted', 'Precedence', 'List-Id', 'Return-Path', 'X-Auto-Response-Suppress', 'X-MUFC-Auto-Reply'];
const header = (message, name) => (message.payload?.headers || []).filter(h => h.name.toLowerCase() === name.toLowerCase()).map(h => h.value).join(' ');
const safe = value => String(value || '').replace(/[\r\n\x00-\x1f\x7f]+/g, ' ').trim();
function addresses(value) {
  return [...String(value || '').matchAll(/[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}/gi)].map(m => m[0].toLowerCase());
}
const ids = value => String(value || '').match(/<[^<>\s]+@[^<>\s]+>/g) || [];
const marked = subject => /^\s*(?:\[NO-REPLY\]|\[DO NOT REPLY\])/i.test(subject);

function notification() {
  const zh = [
    '尊敬的旅客：', '您好！感谢您的来信。',
    '请注意，本邮箱为系统自动邮件发送专用邮箱，无人工值守，您的回复将不会被查阅或处理。',
    '如您需要进一步协助或人工服务，请通过中国东方航空官方客服渠道联系东航客服人员。',
    '感谢您的理解与配合！', '此邮件由系统自动发送，请勿直接回复。'
  ];
  const en = [
    'Dear Passenger,', 'Thank you for your email.',
    'This mailbox is used exclusively for automated system notifications and is not monitored. Replies to this mailbox will not be read or processed.',
    'If you need further assistance or would like to speak with a customer service representative, please contact China Eastern Airlines through its official customer service channels.',
    'Thank you for your understanding and cooperation.', 'This is an automatically generated email. Please do not reply.'
  ];
  const paragraphs = lines => lines.map((p, i) => `<p${i === lines.length - 1 ? ' style="padding:14px 16px;background:#f1f6fd;color:#102c58"' : ''}>${i === lines.length - 1 ? `<strong>${p}</strong>` : p}</p>`).join('');
  const html = emailShell({ subject: '自动回复 / Automated Reply', html: paragraphs(zh) + '<hr style="border:0;border-top:1px solid #dce7f6;margin:28px 0">' + paragraphs(en) });
  return { html, text: [...zh, '', ...en].join('\n\n') };
}

function buildReply({ mailbox, to, subject, messageId, parentId, references = [] }) {
  const { html, text } = notification();
  const boundary = 'lbs_reply_' + crypto.randomBytes(12).toString('hex');
  const encode = value => Buffer.from(value).toString('base64').match(/.{1,76}/g)?.join('\r\n') || '';
  const cleanSubject = safe(subject).replace(/^(?:(?:re|回复|答复)\s*[:：]\s*)+/i, '');
  const title = 'Re: ' + (marked(cleanSubject) ? cleanSubject : '[NO-REPLY] ' + cleanSubject);
  // Fold encoded words so long bilingual subjects remain valid MIME headers.
  const chunks = []; let part = '';
  for (const ch of title) { if (Buffer.byteLength(part + ch) > 42) { chunks.push(part); part = ''; } part += ch; }
  if (part) chunks.push(part);
  return [
    `From: noreply <${safe(mailbox)}>`, `To: ${safe(to)}`,
    `Subject: ${chunks.map(c => '=?UTF-8?B?' + Buffer.from(c).toString('base64') + '?=').join('\r\n ')}`,
    `Message-ID: ${messageId}`, `Date: ${new Date().toUTCString()}`,
    ...(parentId ? [`In-Reply-To: ${parentId}`, `References: ${[...new Set([...references, parentId])].slice(-20).join(' ')}`] : []),
    'Auto-Submitted: auto-replied', 'X-Auto-Response-Suppress: All', 'X-MUFC-Auto-Reply: lbs-v1', 'Precedence: bulk',
    'MIME-Version: 1.0', `Content-Type: multipart/alternative; boundary="${boundary}"`, '',
    `--${boundary}`, 'Content-Type: text/plain; charset=UTF-8', 'Content-Transfer-Encoding: base64', '', encode(text),
    `--${boundary}`, 'Content-Type: text/html; charset=UTF-8', 'Content-Transfer-Encoding: base64', '', encode(html), `--${boundary}--`
  ].join('\r\n');
}

function eligible(message, thread, mailbox, since) {
  if (Number(message.internalDate) < since || !Number.isFinite(Number(message.internalDate))) return null;
  if ((message.labelIds || []).some(label => ['SENT', 'DRAFT', 'SPAM', 'TRASH'].includes(label))) return null;
  const from = addresses(header(message, 'From'));
  if (from.length !== 1 || from[0] === mailbox.toLowerCase() || /^(?:mailer-daemon|postmaster|no[-_.]?reply|do[-_.]?not[-_.]?reply)@/i.test(from[0])) return null;
  const auto = header(message, 'Auto-Submitted').trim();
  if ((auto && auto.toLowerCase() !== 'no') || header(message, 'X-MUFC-Auto-Reply') || header(message, 'List-Id') || /\b(?:bulk|list|junk|auto_reply)\b/i.test(header(message, 'Precedence')) || /\b(?:all|autoreply|oof)\b/i.test(header(message, 'X-Auto-Response-Suppress'))) return null;
  if (header(message, 'Return-Path').trim() === '<>') return null;
  const parentId = ids(header(message, 'Message-ID'))[0];
  const refs = [...ids(header(message, 'In-Reply-To')), ...ids(header(message, 'References'))];
  if (!parentId || !refs.length) return null;
  // Verify an actual original SENT message and its recipient, rather than trusting a subject supplied by a sender.
  const original = (thread.messages || []).find(m => m.labelIds?.includes('SENT')
    && marked(header(m, 'Subject')) && addresses(header(m, 'From')).includes(mailbox.toLowerCase())
    && refs.includes(ids(header(m, 'Message-ID'))[0])
    && addresses(header(m, 'To')).includes(from[0]));
  if (!original) return null;
  const subject = header(message, 'Subject');
  return { to: from[0], subject, parentId, references: refs, newThread: !marked(subject.replace(/^(?:(?:re|回复|答复)\s*[:：]\s*)+/i, '')) };
}

function createService({ db, getClient, now = Date.now, logger = console }) {
  db.exec(`CREATE TABLE IF NOT EXISTS cbs_auto_reply_state (key TEXT PRIMARY KEY, value INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS cbs_auto_replies (incoming_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, recipient TEXT NOT NULL, state TEXT NOT NULL, claimed_at INTEGER NOT NULL, sent_id TEXT, rfc_id TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS cbs_auto_reply_recent ON cbs_auto_replies(thread_id,recipient,claimed_at);
    CREATE TABLE IF NOT EXISTS cbs_auto_reply_checked (id TEXT PRIMARY KEY);`);
  const state = db.prepare('SELECT value FROM cbs_auto_reply_state WHERE key=?');
  const save = db.prepare('INSERT OR REPLACE INTO cbs_auto_reply_state VALUES (?,?)');
  if (!state.get('since')) { save.run('since', now()); save.run('cursor', now()); }
  const seen = db.prepare('SELECT * FROM cbs_auto_replies WHERE incoming_id=?');
  const checked = db.prepare('SELECT 1 FROM cbs_auto_reply_checked WHERE id=?');
  const markChecked = db.prepare('INSERT OR IGNORE INTO cbs_auto_reply_checked VALUES (?)');
  const claim = db.transaction((message, data, rfcId) => {
    const existing = seen.get(message.id);
    if (existing && existing.state !== 'retry') return false;
    db.prepare("INSERT INTO cbs_auto_replies VALUES (?,?,?,'claimed',?,NULL,?) ON CONFLICT(incoming_id) DO UPDATE SET state='claimed',claimed_at=excluded.claimed_at").run(message.id, message.threadId, data.to, now(), rfcId);
    return true;
  });
  let busy = false, timer;
  async function deliver(client, message, data) {
    const rfcId = '<lbs-autoreply-' + crypto.createHash('sha256').update(client.userId + ':' + message.id).digest('hex').slice(0, 40) + '@mufcapp.net>';
    if (!claim(message, data, rfcId)) return false;
    const raw = buildReply({ ...data, mailbox: client.mailbox, messageId: rfcId });
    try {
      const response = await client.gmail.users.messages.send({ userId: client.userId, requestBody: { raw: Buffer.from(raw).toString('base64url'), ...(!data.newThread ? { threadId: message.threadId } : {}) } }, { timeout: 30000, retry: false });
      if (!response.data?.id) throw new Error('Missing Gmail delivery acknowledgement');
      db.prepare("UPDATE cbs_auto_replies SET state='sent',sent_id=? WHERE incoming_id=?").run(response.data.id, message.id);
      logger.info('LBS auto reply sent', { incomingId: message.id, sentId: response.data.id });
      return true;
    } catch (error) {
      const status = Number(error.response?.status || error.code);
      const knownRejection = status >= 400 && status < 500 && status !== 408;
      db.prepare('UPDATE cbs_auto_replies SET state=? WHERE incoming_id=?').run(knownRejection ? 'retry' : 'uncertain', message.id);
      throw error;
    }
  }
  async function poll() {
    if (busy) return;
    busy = true;
    try {
      const client = await getClient();
      client.mailbox = client.userId === 'me' ? (await client.gmail.users.getProfile({ userId: 'me' }, { timeout: 30000 })).data.emailAddress : client.userId;
      if (!addresses(client.mailbox).includes(String(client.mailbox).toLowerCase())) throw new Error('Invalid auto reply mailbox');
      const started = now();
      const q = `after:${Math.floor(Math.max(state.get('since').value, state.get('cursor').value - 600000) / 1000) - 1} -in:sent -in:drafts -in:spam -in:trash`;
      const messages = []; let pageToken;
      do {
        const response = await client.gmail.users.messages.list({ userId: client.userId, q, maxResults: 100, ...(pageToken ? { pageToken } : {}) }, { timeout: 30000 });
        messages.push(...(response.data.messages || [])); pageToken = response.data.nextPageToken;
      } while (pageToken);
      for (const item of messages.reverse()) {
        const existing = seen.get(item.id);
        if (checked.get(item.id) || (existing && existing.state !== 'retry')) continue;
        const message = (await client.gmail.users.messages.get({ userId: client.userId, id: item.id, format: 'metadata', metadataHeaders: METADATA }, { timeout: 30000 })).data;
        if (Number(message.internalDate) < state.get('since').value) { markChecked.run(item.id); continue; }
        // Fast rejection before fetching the thread; no message bodies or attachments are read.
        const references = ids(header(message, 'In-Reply-To') + ' ' + header(message, 'References'));
        if (!references.length) { markChecked.run(item.id); continue; }
        const thread = (await client.gmail.users.threads.get({ userId: client.userId, id: message.threadId, format: 'metadata', metadataHeaders: METADATA }, { timeout: 30000 })).data;
        let data = eligible(message, thread, client.mailbox, state.get('since').value);
        if (!data) {
          // Gmail splits conversations when passengers edit the subject. Verify referenced SENT messages independently.
          for (const reference of [...new Set(references)].reverse().slice(0, 20)) {
            const result = await client.gmail.users.messages.list({ userId: client.userId, q: `in:sent rfc822msgid:${reference.slice(1, -1).replace(/["\\]/g, '')}`, maxResults: 1 }, { timeout: 30000 });
            if (!result.data.messages?.length) continue;
            const original = (await client.gmail.users.messages.get({ userId: client.userId, id: result.data.messages[0].id, format: 'metadata', metadataHeaders: METADATA }, { timeout: 30000 })).data;
            data = eligible(message, { messages: [original] }, client.mailbox, state.get('since').value);
            if (data) break;
          }
        }
        if (data) await deliver(client, message, data);
        markChecked.run(item.id);
      }
      save.run('cursor', started);
    } finally { busy = false; }
  }
  return { poll, deliver, start() {
    if (timer) return;
    const run = () => poll().catch(error => logger.error('LBS auto reply poll failed', { code: error.code || error.response?.status || 'unknown', message: error.message }));
    run(); timer = setInterval(run, 60000); timer.unref?.();
  }, stop() { clearInterval(timer); timer = null; } };
}
module.exports = { notification, buildReply, eligible, createService, METADATA, header };
