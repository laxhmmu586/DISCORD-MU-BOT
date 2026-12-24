'use strict';
const { test } = require('node:test'), assert = require('node:assert/strict'), fs = require('node:fs'), os = require('node:os'), path = require('node:path'), vm = require('node:vm');
const express = require('express');
const { createLargeAttachments } = require('../largeAttachments');
const server = fs.readFileSync('index.js', 'utf8');
const func = name => { const start = server.indexOf(`function ${name}(`); return server.slice(start, server.indexOf('\n}\n', start) + 2); };
const temp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'large-'));

test('files over the Discord limit become download links; the rest stay attachments', async t => {
  const store = createLargeAttachments({ dir: temp() });
  const { files, links } = store.split([{ name: 'a.jpg', attachment: Buffer.alloc(10) }, { name: '../pass port.pdf', attachment: Buffer.from('%PDF-big-file') }], 12);
  assert.deepEqual(files.map(file => file.name), ['a.jpg']);
  assert.equal(links.length, 1);
  const [text] = store.messages(links);
  assert.match(text, /Large attachments \(30 days\)/); assert.match(text, /\(<https:\/\/api\.mufcapp\.net\/attachment-files\/[\w-]{43}>\)/);
  const app = express(); store.mount(app);
  const http = await new Promise(resolve => { const s = app.listen(0, () => resolve(s)); }); t.after(() => http.close());
  const base = `http://127.0.0.1:${http.address().port}/attachment-files/`;
  const found = await fetch(base + links[0].url.split('/').pop());
  assert.equal(found.status, 200); assert.equal(await found.text(), '%PDF-big-file');
  assert.match(found.headers.get('content-disposition'), /^attachment; /); assert.equal(found.headers.get('x-content-type-options'), 'nosniff');
  for (const bad of ['x', 'A'.repeat(43), '..%2f..%2findex.js']) assert.equal((await fetch(base + bad)).status, 404);
});

test('links stop after 30 days, the files are removed, and storage is capped', () => {
  let time = Date.now(); const dir = temp();
  const store = createLargeAttachments({ dir, now: () => time, maxStoredBytes: 20 });
  store.split([{ name: 'a.pdf', attachment: Buffer.alloc(15) }], 1);
  assert.throws(() => store.split([{ name: 'b.pdf', attachment: Buffer.alloc(15) }], 1), /storage is full/);
  time += 29 * 86400000; store.cleanup(); assert.equal(fs.readdirSync(dir).length, 1);
  time += 2 * 86400000; store.cleanup(); assert.equal(fs.readdirSync(dir).length, 0);
});

test('Miss Flight takes 30 MB per file and 90 MB in total; the wrong baggage form keeps 8 MB', () => {
  const ctx = vm.createContext({ Buffer, sanitizeCbsText: value => String(value || '') });
  vm.runInContext(func('sanitizeContactAttachments'), ctx);
  const file = mb => ({ filename: `${mb}.pdf`, mimeType: 'application/pdf', contentBase64: 'A'.repeat(Math.ceil(mb * 1024 * 1024 / 3) * 4) });
  assert.equal(ctx.sanitizeContactAttachments([file(29.9)], 30, 90).length, 1);
  assert.equal(ctx.sanitizeContactAttachments([file(31)], 30, 90).length, 0);
  assert.equal(ctx.sanitizeContactAttachments([file(29), file(29), file(29), file(29)], 30, 90).length, 3);
  assert.equal(ctx.sanitizeContactAttachments([file(9)]).length, 0);
});

test('240 and Miss Flight send a large file as a link after the record', async () => {
  for (const [name, channel, args] of [['sendTransit240ToDiscord', 'TRANSIT_240_DISCORD_CHANNEL_ID', data => [{ attachments: [{ name: 'p.pdf', data }] }]],
    ['sendContactFormToDiscord', 'CONTACT_FORM_DISCORD_CHANNEL_ID', data => [{ language: 'en' }, [{ filename: 'p.pdf', contentBase64: data }]]]]) {
    const sent = [];
    const ctx = vm.createContext({ Buffer, String, DISCORD_UPLOAD_BYTES: 100, [channel]: 'x', CONTACT_FORM_DISCORD_ROLE_ID: 'r', sanitizeCbsText: value => String(value || ''),
      largeAttachments: createLargeAttachments({ dir: temp() }), client: { channels: { fetch: async () => ({ isTextBased: () => true, send: async message => sent.push(message) }) } } });
    for (const part of ['discordFileBatches', 'sanitizeCbsDiscordAttachmentName', 'buildCbsDiscordAttachmentFiles', 'sanitizeTransit240AttachmentName', 'buildTransit240DiscordFiles', 'formatTransit240Date', name]) vm.runInContext((part === name ? 'async ' : '') + func(part), ctx);
    await ctx[name](...args(Buffer.alloc(500).toString('base64')));
    assert.equal(sent.length, 2, name); assert.equal(sent[0].files.length, 0); assert.match(sent[1].content, /attachment-files/);
  }
});
