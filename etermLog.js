'use strict';
// Today's complete Eterm log from Google Drive, for the Flight Control page on phones and the web.
// The text stays in memory only. Without access to the folder the callers keep using the SY/BND
// sections that desktops publish.
const { createHash, randomBytes } = require('node:crypto');
const path = require('node:path');
const { FILE_BOUNDARY, operationalDate, SUPPORTED_FLIGHTS } = require('./flightContext');

const FOLDER_ID = process.env.ETERM_LOG_FOLDER_ID || '1ShmxrxPLFd27Wf4JTuuZ1fdaU2zEcNV2';
const MAX_BYTES = 60 * 1024 * 1024;
const RECENT_MS = 48 * 3600000;

function driveSource(drive, folderId = FOLDER_ID) {
  return {
    async list() {
      const files = [];
      let pageToken;
      do {
        const { data } = await drive.files.list({
          q: `'${folderId}' in parents and trashed = false`, pageSize: 1000, pageToken,
          fields: 'nextPageToken,files(id,name,modifiedTime,size,md5Checksum)', supportsAllDrives: true, includeItemsFromAllDrives: true,
        }, { timeout: 15000 });
        files.push(...(data.files || []));
        pageToken = data.nextPageToken;
      } while (pageToken);
      return files;
    },
    async read(id) {
      const { data } = await drive.files.get({ fileId: id, alt: 'media', supportsAllDrives: true }, { responseType: 'arraybuffer', timeout: 60000 });
      return Buffer.from(data).toString('utf8');
    },
  };
}
function runWorker(workerData) {
  const { Worker } = require('node:worker_threads');
  return new Promise((resolve, reject) => {
    const worker = new Worker(path.join(__dirname, 'etermLogWorker.js'), { workerData });
    const timer = setTimeout(() => { worker.terminate(); reject(Error('Eterm log parsing timed out.')); }, 60000);
    worker.once('message', text => { clearTimeout(timer); resolve(JSON.parse(text)); worker.terminate(); });
    worker.once('error', error => { clearTimeout(timer); reject(error); });
    worker.once('exit', code => { clearTimeout(timer); reject(Error('Eterm log worker stopped: ' + code)); });
  });
}

class EtermLog {
  constructor({ source, operationalLog = () => '', completed = () => ({}), onChange = () => {}, onSections = () => {}, parse = runWorker, now = Date.now, interval = 30000 }) {
    Object.assign(this, { source, operationalLog, completed, onChange, onSections, parse, now, interval });
    this.texts = new Map(); this.at = -Infinity; this.pending = null; this.current = null; this.error = '';
  }
  refresh() {
    if (!this.pending) this.pending = this.load().then(() => { this.error = ''; }, error => {
      if (this.error !== error.message) console.warn('Eterm log:', error.message);
      this.error = error.message;
    }).finally(() => { this.pending = null; this.at = this.now(); });
    return this.pending;
  }
  async load() {
    const files = (await this.source.list())
      .filter(file => /\.log$/i.test(String(file.name || '').trim()) && this.now() - Date.parse(file.modifiedTime) < RECENT_MS)
      .sort((a, b) => a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
    if (!files.length) throw Error('No recent .log files in the Eterm log folder.');
    if (files.reduce((sum, file) => sum + Number(file.size || 0), 0) > MAX_BYTES) throw Error('The Eterm log folder is too large to read.');
    const texts = new Map();
    for (const file of files) {
      const version = file.modifiedTime + '|' + (file.md5Checksum || file.size);
      const known = this.texts.get(file.id);
      texts.set(file.id, known?.version === version ? known : { version, text: await this.source.read(file.id) });
    }
    this.texts = texts;
    const date = operationalDate(new Date(this.now()));
    // SY/BND published by desktops can be newer than the Drive copy; the latest section wins.
    const log = [...texts.values()].map(item => item.text).concat(this.operationalLog() || []).join(FILE_BOUNDARY);
    const signature = createHash('sha256').update(date).update(log).digest('hex');
    // Handed over every time: the day store may have been emptied in between.
    if (this.current?.signature === signature) return this.publish();
    const completed = Object.fromEntries(SUPPORTED_FLIGHTS.map(flight => [flight, this.completed(flight, date)]));
    this.current = { date, signature, ...await this.parse({ log, date, completed, now: this.now() }) };
    this.publish();
    this.onChange(date, Object.keys(this.current.flights));
  }
  publish() {
    if (!this.current?.sections || this.current.date !== operationalDate(new Date(this.now()))) return;
    try { this.onSections(this.current.sections); } catch (error) { console.warn('Eterm log SY/BND:', error.message); }
  }
  // Keeps the flight list current when no desktop is open.
  start(every = 60000) {
    const run = () => { if (this.now() - this.at >= this.interval) this.refresh(); };
    run(); this.timer = setInterval(run, every); this.timer.unref?.();
  }
  // Starts a refresh when due; `wait` > 0 also waits for it, for that long at most.
  async touch(wait = 0) {
    if (!this.pending && this.now() - this.at < this.interval) return;
    const refresh = this.refresh();
    if (!wait) return;
    let timer;
    await Promise.race([refresh, new Promise(resolve => { timer = setTimeout(resolve, wait); })]);
    clearTimeout(timer);
  }
  peek(flight, date) {
    const found = this.current?.date === date ? this.current.flights[flight] : null;
    return found ? { ...structuredClone(found), signature: this.current.signature } : null;
  }
  // Starts a refresh when due. Only the very first answer waits for it, and never for long.
  async get(flight, date, wait = 8000) {
    if (date !== operationalDate(new Date(this.now()))) return null;
    if (this.pending || this.now() - this.at >= this.interval) {
      const refresh = this.refresh();
      if (!this.peek(flight, date) && !this.error) {
        let timer;
        await Promise.race([refresh, new Promise(resolve => { timer = setTimeout(resolve, wait); })]);
        clearTimeout(timer);
      }
    }
    return this.peek(flight, date);
  }
}

// GD CHECK and MEAL ORDER compare the log with Gmail, in the background so no page waits for mail.
class MailChecks {
  constructor({ getGdCheckEmail, getLatestMealOrderEmail, onChange = () => {}, now = Date.now, ttl = 60000 }) {
    Object.assign(this, { getGdCheckEmail, getLatestMealOrderEmail, onChange, now, ttl });
    this.cache = new Map();
  }
  get(sy, crew) {
    const { flightNo, flightDate, aircraftRegistration = '' } = sy;
    const key = createHash('sha256').update(JSON.stringify([flightNo, flightDate, aircraftRegistration, crew])).digest('hex');
    let entry = this.cache.get(key);
    if (!entry) {
      // Keep showing the last meal order while a changed crew list is checked again.
      const last = [...this.cache.values()].filter(item => item.flight === flightNo + flightDate).at(-1);
      entry = { flight: flightNo + flightDate, at: -Infinity, gd: null, meal: last?.meal || null };
      this.cache.set(key, entry);
      if (this.cache.size > 40) this.cache.delete(this.cache.keys().next().value);
    }
    if (!entry.pending && this.now() - entry.at >= this.ttl) {
      const before = JSON.stringify([entry.gd, entry.meal]);
      entry.pending = Promise.all([
        crew.length ? this.getGdCheckEmail(flightNo, flightDate, crew, `GD for ${flightNo}/${flightDate}`, { flightNo, flightDate, aircraftRegistration }) : null,
        this.getLatestMealOrderEmail(flightNo, flightDate),
      ]).then(([gd, meal]) => { entry.gd = gd; entry.meal = meal; }, error => console.warn('Flight Control mail checks:', error.message))
        .finally(() => { entry.pending = null; entry.at = this.now(); if (JSON.stringify([entry.gd, entry.meal]) !== before) this.onChange(flightNo); });
    }
    return entry;
  }
  apply(sy, crew, spml) {
    const { gd, meal } = this.get(sy, crew);
    const step = sy.crewApis?.steps?.find(item => item.key === 'gdCheck');
    if (step && !step.complete) {
      // No GD mail yet means "not done yet"; only a GD that does not match is a problem.
      const reason = gd?.reason || (crew.length ? 'Waiting for the GD email.' : 'No crew list in the Eterm log yet.');
      Object.assign(step, { complete: Boolean(gd?.complete), searched: Boolean(gd?.found), source: 'gmail', time: gd?.complete ? String(gd.sentAt || '').slice(11, 19) : '',
        detailText: gd?.found ? gd.detailText || '' : '', reason, tooltip: gd?.complete ? 'GD matches the flight, date, aircraft and crew.' : reason });
    }
    if (meal) { const { authMode, userId, query, messageId, ...shown } = meal; spml.email = { ...shown, source: 'gmail' }; }
    else spml.email = { found: false, source: 'gmail', reason: 'Checking the meal order email.' };
  }
}
// The App Store review account never sees document numbers, whatever its other masking does.
// The fields are empty on purpose: the pages then list NO TICKET warnings, and the owner wants
// reviewers to see warnings. Numbers inside sentences become stand-ins; the random key exists
// only in this process, so a stand-in cannot be traced back.
const STAND_IN_KEY = randomBytes(32);
const standIn = value => '•••' + createHash('sha256').update(STAND_IN_KEY).update(value).digest('hex').slice(0, 6).toUpperCase();
function withoutDocuments(value) {
  if (Array.isArray(value)) return value.map(withoutDocuments);
  // Sentences carry ticket numbers too ("Adult ticket 781… is present").
  if (typeof value === 'string') return value.replace(/(?<!\d)\d{13}(?!\d)/g, standIn);
  if (!value || typeof value !== 'object') return value;
  return Object.fromEntries(Object.entries(value).map(([key, item]) =>
    [key, typeof item === 'string' && item.trim() && /passports?_?(?:no|number|num)?$/i.test(key) ? standIn(item.trim().toUpperCase())
      : typeof item !== 'object' && /(?:passport|ticket|tkt|document|doc)s?_?(?:no|number|num)?$/i.test(key) ? '' : withoutDocuments(item)]));
}
module.exports = { EtermLog, MailChecks, driveSource, withoutDocuments, FOLDER_ID };
