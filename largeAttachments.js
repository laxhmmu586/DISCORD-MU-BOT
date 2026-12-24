'use strict';
// Discord takes about 10 MB per message on this server. Bigger attachments are kept here for
// 30 days and the Discord message carries a download link instead. The link holds a random
// 256-bit token, so only people who were given it can open the file.
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const KEEP_DAYS = 30;
const DAY = 24 * 60 * 60 * 1000;
const MAX_STORED_BYTES = 5 * 1024 * 1024 * 1024;
const BASE_URL = 'https://api.mufcapp.net';
const TOKEN = /^[A-Za-z0-9_-]{43}$/;

function createLargeAttachments({ dir = path.join(__dirname, 'data', 'large-attachments'), now = Date.now, baseUrl = BASE_URL, maxStoredBytes = MAX_STORED_BYTES } = {}) {
  const folders = () => { try { return fs.readdirSync(dir).filter(name => TOKEN.test(name)); } catch { return []; } };
  const find = token => {
    if (!TOKEN.test(token)) return null;
    try {
      const name = fs.readdirSync(path.join(dir, token))[0];
      const file = path.join(dir, token, name), stat = fs.statSync(file);
      return now() - stat.mtimeMs > KEEP_DAYS * DAY ? null : { file, name, size: stat.size };
    } catch { return null; }
  };
  const cleanup = () => {
    for (const token of folders()) if (!find(token)) fs.rmSync(path.join(dir, token), { recursive: true, force: true });
  };
  const save = file => {
    const stored = folders().reduce((sum, token) => sum + (find(token)?.size || 0), 0);
    if (stored + file.attachment.length > maxStoredBytes) throw new Error('Large attachment storage is full. Please use a smaller file.');
    const token = crypto.randomBytes(32).toString('base64url');
    const name = String(file.name || 'attachment').replace(/[^a-z0-9_.-]/gi, '_').replace(/^\.+/, '').slice(0, 80) || 'attachment';
    const folder = path.join(dir, token);
    fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
    const target = path.join(folder, name);
    fs.writeFileSync(target, file.attachment, { mode: 0o600 });
    const time = new Date(now());
    fs.utimesSync(target, time, time);
    return { name, bytes: file.attachment.length, url: `${baseUrl}/attachment-files/${token}` };
  };
  return {
    cleanup,
    /// Keeps what fits in a Discord message and stores the rest.
    split(files, maxBytes) {
      const small = [], links = [];
      for (const file of files) {
        if ((file?.attachment?.length || 0) > maxBytes) links.push(save(file)); else small.push(file);
      }
      return { files: small, links };
    },
    /// The Discord messages with the links (a message holds at most 2000 characters).
    messages(links) {
      const output = [];
      for (let index = 0; index < links.length; index += 8) {
        output.push([`**Large attachments (${KEEP_DAYS} days)**`, ...links.slice(index, index + 8)
          .map(link => `[${link.name}](<${link.url}>) (${(link.bytes / 1048576).toFixed(1)} MB)`)].join('\n'));
      }
      return output;
    },
    mount(app) {
      app.get('/attachment-files/:token', (req, res) => {
        res.set({ 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex', 'Referrer-Policy': 'no-referrer' });
        const found = find(req.params.token);
        if (!found) return res.status(404).type('text').send('This file is no longer available.');
        // Always a download: a submitted file is never shown as a page of this site.
        res.set({ 'Content-Type': 'application/octet-stream', 'Content-Disposition': `attachment; filename="${found.name}"`, 'Content-Length': String(found.size) });
        return fs.createReadStream(found.file).on('error', () => res.destroy()).pipe(res);
      });
      cleanup();
      setInterval(cleanup, DAY).unref();
    }
  };
}

module.exports = { createLargeAttachments, KEEP_DAYS };
