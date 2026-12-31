'use strict';
// Bag Room: the daily "BAGGAGE CONTAINER UTILIZATION" (BCU) sheet that LAXOPS mails as a PDF.
// The PDF is read into rows; the app ticks each container
// (LINE# on paper), fills in its number and types its count.
/** LAKE 2026-12-30: the finished BCU goes to this Discord channel. */
const CHANNEL_ID = '1252033117280010291';
// LAXOPS mails from both: nearly every day from the first, now and then from the second.
const SENDERS = ['laxhmxh@typeb.swissport.net', 'laxhmxh@hallmark-aviation.com'];
const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
// LAKE 2026-12-30: read the mailbox three times a day, morning, afternoon and evening, not every minute.
const READ_HOURS = [7, 14, 21];
const LA_TIME = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Los_Angeles', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', hourCycle: 'h23' });
const clean = text => String(text || '').replace(/\s+/g, ' ').trim();

// ---- The PDF ----

/** The text runs of every page: { text, x, y, w, size, page }, y from the top of the page. */
async function readItems(buffer) {
  const { getDocument } = await import('./vendor/pdfjs/pdf.mjs');
  const loading = getDocument({ data: new Uint8Array(buffer), isEvalSupported: false });
  try {
    const pdf = await loading.promise, items = [];
    for (let number = 1; number <= pdf.numPages; number++) {
      const page = await pdf.getPage(number), height = page.getViewport({ scale: 1 }).height;
      for (const item of (await page.getTextContent()).items) {
        if (!item.str?.trim()) continue;
        items.push({ text: item.str, x: item.transform[4], y: height - item.transform[5], w: item.width, size: Math.abs(item.transform[3]) || 10, page: number });
      }
      page.cleanup();
    }
    return items;
  } finally { await loading.destroy(); }
}

/** Lines from top to bottom, each with its cells from left to right. Words of one cell stand close together. */
function toLines(items) {
  const lines = [];
  for (const item of [...items].sort((a, b) => a.page - b.page || a.y - b.y || a.x - b.x)) {
    const line = lines[lines.length - 1];
    if (line && line.page === item.page && item.y - line.y < item.size * 0.6) line.items.push(item);
    else lines.push({ page: item.page, y: item.y, items: [item] });
  }
  return lines.map(({ items: found }) => {
    const cells = [];
    for (const item of found.sort((a, b) => a.x - b.x)) {
      const cell = cells[cells.length - 1], gap = cell ? item.x - cell.right : Infinity;
      if (gap < item.size * 0.7) {
        cell.text += (gap > item.size * 0.12 ? ' ' : '') + item.text;
        cell.right = Math.max(cell.right, item.x + item.w);
      } else cells.push({ text: item.text, left: item.x, right: item.x + item.w });
    }
    return cells.map(cell => ({ ...cell, text: clean(cell.text), center: (cell.left + cell.right) / 2 }));
  });
}

/** Day and month to a date in the year that lies closest to `near` (ms). */
function nearestDate(day, month, near) {
  const year = new Date(near).getUTCFullYear();
  return [year - 1, year, year + 1].map(y => new Date(Date.UTC(y, month, day, 20)))
    .filter(date => date.getUTCMonth() === month && date.getUTCDate() === day)
    .sort((a, b) => Math.abs(a - near) - Math.abs(b - near))[0]?.toISOString().slice(0, 10) || '';
}

/** "30-Dec", "28DEC26", "12-30-26" (month first) … */
function findDate(text, near) {
  const upper = String(text || '').toUpperCase();
  const named = upper.match(new RegExp(`(?<!\\d)(\\d{1,2})[\\s-]*(${MONTHS.join('|')})`));
  if (named) return nearestDate(Number(named[1]), MONTHS.indexOf(named[2]), near);
  const numeric = upper.match(/(?<!\d)(\d{1,2})[-/](\d{1,2})(?:[-/]\d{2,4})?(?!\d)/);
  return numeric ? nearestDate(Number(numeric[2]), Number(numeric[1]) - 1, near) : '';
}

/** The sheet, or an error that says what could not be read. */
function parseSheet(items, { subject = '', received = Date.now() } = {}) {
  const lines = toLines(items), text = cells => cells.map(cell => cell.text).join(' ');
  const headAt = lines.findIndex(cells => /DESCRIPTION/i.test(text(cells)) && /COUNT/i.test(text(cells)) && /ULD/i.test(text(cells)));
  if (headAt < 0) throw Error('No DESCRIPTION / ULD NUMBER / COUNT table was found in the PDF.');
  const column = pattern => lines[headAt].find(cell => pattern.test(cell.text))?.center;
  const at = { description: column(/^DESCRIPTION/i), line: column(/^LINE/i), dest: column(/^DEST/i), count: column(/^COUNT/i) };
  if (Object.values(at).some(value => value === undefined)) throw Error('The columns of the table in the PDF are not the usual ones.');
  // Texts are centred in their columns, so the borders follow from the centres of the headings.
  const half = (at.count - at.dest) / 2;
  const borders = [(at.description + at.line) / 2, at.line + (at.line - at.description) / 3, at.dest - half, at.dest + half, at.count + half];
  const place = cell => borders.filter(border => cell.center > border).length;

  const sheet = { flight: '', date: '', sector: '', registration: '', gate: '', pax: '', rows: [], totalText: '', preparedBy: '', notes: [] };
  const top = lines.slice(0, headAt).map(text);
  for (const line of top) {
    const pax = line.match(/PAX\s*COUNT\s*:?\s*(.*?)\s*GATE\s*:?\s*(.*)$/i);
    if (pax) { sheet.pax = pax[1]; sheet.gate = pax[2]; }
    const flight = line.match(/FLIGHT\s*:?\s*([A-Z]{2}\s?\d{3,4})\b\s*DATE\s*:?\s*(.*?)\s*SECTOR\s*:?\s*(.*?)\s*REGISTRATION\s*:?\s*(.*)$/i);
    if (flight) Object.assign(sheet, { flight: flight[1].replace(/\s/g, '').toUpperCase(), date: findDate(flight[2], received), sector: flight[3], registration: flight[4] });
  }
  if (!sheet.flight) throw Error('The flight number was not found in the PDF.');
  // The PDF starts from yesterday's file. If its date and the subject's differ, the one closest to the day of the email is right.
  const other = findDate(subject, received), away = date => Math.abs(Date.parse(date + 'T20:00:00Z') - received);
  if (other && (!sheet.date || away(other) < away(sheet.date))) sheet.date = other;
  if (!sheet.date) throw Error('The flight date was not found in the PDF.');

  const seen = {};
  let index = headAt + 1;
  for (; index < lines.length; index++) {
    const cells = lines[index];
    if (/^(PREPARED\s*BY|TOTAL)\b/i.test(cells[0]?.text || '')) break;
    const columns = Array.from({ length: 6 }, (_, i) => clean(cells.filter(cell => place(cell) === i).map(cell => cell.text).join(' ')));
    const [description, , uld, dest, count, note] = columns;
    if (!description) continue; // the empty rows and the sum of the counts
    const number = (seen[description] = (seen[description] || 0) + 1);
    const [, type = '', serial = ''] = uld.match(/^([A-Z]{3})\b\s*(.*)$/i) || [];
    const container = Boolean(type) && !/\//.test(uld);
    sheet.rows.push({ key: `${description}#${number}`, description, type: container ? type.toUpperCase() : '', uld: container ? serial : '', dest,
      count: /^\d{1,4}$/.test(count) ? Number(count) : null, note: clean([container ? '' : uld, note].filter(Boolean).join(' · ')) });
  }
  if (!sheet.rows.length) throw Error('The table in the PDF has no rows.');
  const foot = lines.slice(index);
  if (foot[0]) {
    const total = foot[0].findIndex(cell => /^TOTAL/i.test(cell.text));
    if (total >= 0) {
      sheet.totalText = foot[0][total + 1]?.text || '';
      sheet.notes.push(...foot[0].slice(total + 2).map(cell => cell.text));
    }
    for (const cells of foot.slice(1)) for (const cell of cells) {
      if (cell.center < borders[0] && !sheet.preparedBy) sheet.preparedBy = cell.text;
      else if (!/^BULK\s*\/\s*SPECIAL/i.test(cell.text)) sheet.notes.push(cell.text);
    }
  }
  return sheet;
}

const readSheet = async (buffer, mail) => parseSheet(await readItems(buffer), mail);

// ---- What is saved ----

/** LAKE 2026-12-30: the "17 PAX" beside a container is not shown, in the app or on the picture. */
const shownNote = note => /PAX/i.test(note) ? '' : note;

/** The kinds of containers, in the order of the paper. "BT INT · OVR FLOW" is a kind of its own, "17 PAX" is
 *  not; a row without a note belongs to the kind above it. */
function groupsOf(rows) {
  const groups = [];
  for (const row of rows) if (row.type) {
    const last = groups.at(-1);
    if (last && last.description === row.description && (!row.note || row.note === last.raw)) { last.keys.push(row.key); continue; }
    const note = shownNote(row.note), title = clean(`${row.description} ${note}`);
    const same = groups.filter(group => group.title === title).length;
    groups.push({ id: same ? `${title}#${same + 1}` : title, title, description: row.description, note, keys: [row.key], raw: row.note });
  }
  return groups;
}

/** The groups with the containers where they were dragged to. What the latest email added, or whose kind it dropped, stays where the paper has it. */
function arrange(rows, places) {
  const groups = groupsOf(rows);
  if (!places) return groups;
  const left = new Set(groups.flatMap(group => group.keys));
  const placed = groups.map(group => (places[group.id] || []).filter(key => left.delete(key)));
  return groups.map((group, i) => ({ ...group, keys: [...placed[i], ...group.keys.filter(key => left.has(key))] }));
}

/** Rows added in the app wait in this group, above the first kind, until they are dragged into one (LAKE, 2026-12-31). */
const NEW = 'NEW', ADDED_KEY = /^\+[A-Z0-9-]{8,40}$/i, MOST_ADDED = 60;

/** The rows of the email with those added in the app in front. */
function withAdded(rows, added) {
  const first = rows.find(row => row.type);
  return [...added.map(key => ({ key, description: NEW, type: first?.type || 'AKE', uld: '', dest: first?.dest || '', count: null, note: '' })), ...rows];
}
/** "14 AKE'S" with what was added and deleted. */
const totalTextOf = (text, by) => by ? text.replace(/\d+/, number => Math.max(0, Number(number) + by)) : text;

function createStore({ db, now = Date.now }) {
  db.exec(`CREATE TABLE IF NOT EXISTS bcu_sheets (flight_date TEXT NOT NULL, flight_no TEXT NOT NULL, received INTEGER NOT NULL,
      sheet TEXT NOT NULL, revision INTEGER NOT NULL, PRIMARY KEY(flight_date, flight_no));
    CREATE TABLE IF NOT EXISTS bcu_marks (flight_date TEXT NOT NULL, flight_no TEXT NOT NULL, row_key TEXT NOT NULL,
      checked INTEGER NOT NULL DEFAULT 0, count INTEGER, count_set INTEGER NOT NULL DEFAULT 0, uld TEXT, updated_by TEXT NOT NULL, updated_at INTEGER NOT NULL,
      PRIMARY KEY(flight_date, flight_no, row_key));
    CREATE TABLE IF NOT EXISTS bcu_mail (id TEXT PRIMARY KEY, received INTEGER NOT NULL, subject TEXT NOT NULL, error TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS bcu_reads (id INTEGER PRIMARY KEY CHECK(id=1), slot TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS bcu_sent (flight_date TEXT NOT NULL, flight_no TEXT NOT NULL, sent_at INTEGER NOT NULL, sent_by TEXT NOT NULL, PRIMARY KEY(flight_date, flight_no));
    CREATE TABLE IF NOT EXISTS bcu_places (flight_date TEXT NOT NULL, flight_no TEXT NOT NULL, places TEXT NOT NULL, updated_by TEXT NOT NULL, updated_at INTEGER NOT NULL,
      PRIMARY KEY(flight_date, flight_no));
    CREATE TABLE IF NOT EXISTS bcu_edits (flight_date TEXT NOT NULL, flight_no TEXT NOT NULL, added TEXT NOT NULL, removed TEXT NOT NULL, updated_by TEXT NOT NULL,
      updated_at INTEGER NOT NULL, PRIMARY KEY(flight_date, flight_no));`);
  const one = db.prepare('SELECT * FROM bcu_sheets WHERE flight_date=? AND flight_no=?');
  const all = db.prepare('SELECT flight_date, flight_no FROM bcu_sheets ORDER BY flight_date DESC, flight_no LIMIT 60');
  const marksOf = db.prepare('SELECT * FROM bcu_marks WHERE flight_date=? AND flight_no=?');
  const markOf = db.prepare('SELECT * FROM bcu_marks WHERE flight_date=? AND flight_no=? AND row_key=?');
  const putMark = db.prepare('INSERT OR REPLACE INTO bcu_marks VALUES(?,?,?,?,?,?,?,?,?)');
  const bump = db.prepare('UPDATE bcu_sheets SET revision=revision+1 WHERE flight_date=? AND flight_no=?');
  // A corrected email replaces the rows; ticks and counts are kept apart, by row.
  const putSheet = db.prepare(`INSERT INTO bcu_sheets VALUES(?,?,?,?,1) ON CONFLICT(flight_date, flight_no)
    DO UPDATE SET received=excluded.received, sheet=excluded.sheet, revision=revision+1 WHERE excluded.received>=bcu_sheets.received`);
  const sentOf = db.prepare('SELECT sent_at FROM bcu_sent WHERE flight_date=? AND flight_no=?');
  const putSent = db.prepare('INSERT OR REPLACE INTO bcu_sent VALUES(?,?,?,?)');
  const placesOf = db.prepare('SELECT places FROM bcu_places WHERE flight_date=? AND flight_no=?');
  const putPlaces = db.prepare('INSERT OR REPLACE INTO bcu_places VALUES(?,?,?,?,?)');
  const readPlaces = (date, flight) => JSON.parse(placesOf.get(date, flight)?.places || 'null');
  // Kept apart from the sheet too: a corrected email neither brings a deleted row back nor drops an added one.
  const editsOf = db.prepare('SELECT added, removed FROM bcu_edits WHERE flight_date=? AND flight_no=?');
  const putEdits = db.prepare('INSERT OR REPLACE INTO bcu_edits VALUES(?,?,?,?,?,?)');
  const readEdits = (date, flight) => {
    const row = editsOf.get(date, flight);
    return { added: JSON.parse(row?.added || '[]'), removed: JSON.parse(row?.removed || '[]') };
  };
  const mail = db.prepare('SELECT id FROM bcu_mail WHERE id=?');
  const putMail = db.prepare('INSERT OR REPLACE INTO bcu_mail VALUES(?,?,?,?)');
  const lastMail = db.prepare('SELECT * FROM bcu_mail ORDER BY received DESC LIMIT 1');

  function view(date, flight) {
    const list = all.all().map(row => ({ date: row.flight_date, flight: row.flight_no }));
    const last = lastMail.get();
    const warning = last?.error ? `The PDF of "${last.subject}" could not be read. ${last.error}` : '';
    const row = date ? one.get(date, flight) : list[0] && one.get(list[0].date, list[0].flight);
    if (!row) return { sheet: null, list, warning };
    const sent = sentOf.get(row.flight_date, row.flight_no);
    const marks = new Map(marksOf.all(row.flight_date, row.flight_no).map(mark => [mark.row_key, mark]));
    const { rows: mailed, ...sheet } = JSON.parse(row.sheet);
    const { added, removed } = readEdits(row.flight_date, row.flight_no), gone = new Set(removed), rows = withAdded(mailed, added);
    let merged = rows.map(item => {
      const mark = marks.get(item.key);
      marks.delete(item.key);
      return { ...item, note: item.type ? shownNote(item.note) : item.note, checked: Boolean(mark?.checked), count: mark?.count_set ? mark.count : item.count, uld: mark?.uld ?? item.uld };
    });
    const places = readPlaces(row.flight_date, row.flight_no), groups = arrange(rows, places)
      .map(group => ({ ...group, keys: group.keys.filter(key => !gone.has(key)) })).filter(group => group.id !== NEW || group.keys.length);
    merged = merged.filter(item => !gone.has(item.key));
    const byKey = new Map(merged.map(item => [item.key, item]));
    for (const group of groups) for (const key of group.keys) byKey.get(key).group = group.id;
    // A container that was dragged takes the name of its new kind, in the app and on the picture. A note stands in the first row.
    if (places || added.length) merged = [...groups.flatMap(group => group.keys.map((key, i) => ({ ...byKey.get(key), description: group.description, note: i ? '' : group.note }))),
      ...merged.filter(item => !item.group)];
    // Counted before a corrected email dropped the row: it stays in sight instead of vanishing from the total.
    for (const mark of marks.values()) if (!gone.has(mark.row_key) && (mark.checked || mark.count || mark.uld)) {
      merged.push({ key: mark.row_key, description: mark.row_key.replace(/#\d+$/, ''), type: '', uld: mark.uld || '', dest: '', note: 'Not in the latest email', checked: Boolean(mark.checked), count: mark.count });
    }
    const change = added.length - rows.filter(item => gone.has(item.key)).length;
    return { sheet: { ...sheet, totalText: totalTextOf(sheet.totalText, change), date: row.flight_date, flight: row.flight_no, revision: row.revision, received: new Date(row.received).toISOString(), sent: sent ? new Date(sent.sent_at).toISOString() : null,
      groups: groups.map(({ id, title }) => ({ id, title })), rows: merged, total: merged.reduce((sum, item) => sum + (item.count || 0), 0) }, list, warning };
  }
  const mark = db.transaction((body, by) => {
    const { date, flight, key } = body || {};
    const row = typeof date === 'string' && typeof flight === 'string' && typeof key === 'string' && one.get(date, flight);
    const old = row && markOf.get(date, flight, key);
    const { added, removed } = row ? readEdits(date, flight) : {};
    if (!row || removed.includes(key) || !old && !added.includes(key) && !JSON.parse(row.sheet).rows.some(item => item.key === key)) throw Object.assign(Error('This row is no longer in the BCU. Refresh the page.'), { status: 409 });
    const next = { checked: old?.checked || 0, count: old?.count ?? null, set: old?.count_set || 0, uld: old?.uld ?? null };
    if (body.checked !== undefined) {
      if (typeof body.checked !== 'boolean') throw Object.assign(Error('Invalid tick.'), { status: 400 });
      next.checked = Number(body.checked);
    }
    if (body.count !== undefined) {
      if (body.count !== null && !(Number.isInteger(body.count) && body.count >= 0 && body.count <= 9999)) throw Object.assign(Error('The count must be a number from 0 to 9999.'), { status: 400 });
      next.count = body.count;
      next.set = 1;
    }
    if (body.uld !== undefined) {
      const uld = typeof body.uld === 'string' ? body.uld.toUpperCase().replace(/\s/g, '') : null;
      if (uld === null || !/^[A-Z0-9]{0,12}$/.test(uld)) throw Object.assign(Error('The container number may have letters and digits only.'), { status: 400 });
      next.uld = uld;
    }
    putMark.run(date, flight, key, next.checked, next.count, next.set, next.uld, by, now());
    bump.run(date, flight);
  });
  /** Puts a container into `group`, in front of the container `before`, or at the end without it. */
  const move = db.transaction((body, by) => {
    const { date, flight, key, group, before } = body || {};
    const row = typeof date === 'string' && typeof flight === 'string' && one.get(date, flight);
    const { added, removed } = row ? readEdits(date, flight) : {};
    // A deleted row keeps its place here, for when it is put back.
    const groups = row ? arrange(withAdded(JSON.parse(row.sheet).rows, added), readPlaces(date, flight)) : [];
    const from = groups.find(item => item.keys.includes(key)), to = groups.find(item => item.id === group);
    if (!from || !to || removed.includes(key) || group === NEW && from !== to) throw Object.assign(Error('This container or its group is no longer in the BCU. Refresh the page.'), { status: 409 });
    if (key === before) return;
    from.keys.splice(from.keys.indexOf(key), 1);
    const at = to.keys.indexOf(before);
    to.keys.splice(at < 0 ? to.keys.length : at, 0, key);
    putPlaces.run(date, flight, JSON.stringify(Object.fromEntries(groups.map(item => [item.id, item.keys]))), by, now());
    bump.run(date, flight);
  });
  /** A new row, with a key made by the phone: sent twice, it is still one row. */
  const add = db.transaction((body, by) => {
    const { date, flight, key } = body || {};
    if (typeof key !== 'string' || !ADDED_KEY.test(key)) throw Object.assign(Error('This row cannot be added.'), { status: 400 });
    if (typeof date !== 'string' || typeof flight !== 'string' || !one.get(date, flight)) throw Object.assign(Error('This BCU was not found. Refresh the page.'), { status: 409 });
    const { added, removed } = readEdits(date, flight);
    if (added.includes(key)) return;
    if (added.length >= MOST_ADDED) throw Object.assign(Error('Too many rows were added to this BCU.'), { status: 400 });
    putEdits.run(date, flight, JSON.stringify([...added, key]), JSON.stringify(removed), by, now());
    bump.run(date, flight);
  });
  /** Deletes the row of a container, or puts it back with what was filled in (`undo`). BULK and GATE ITEMS stay. */
  const remove = db.transaction((body, by) => {
    const { date, flight, key, undo } = body || {};
    const row = typeof date === 'string' && typeof flight === 'string' && one.get(date, flight);
    const { added, removed } = row ? readEdits(date, flight) : {};
    if (!row || !withAdded(JSON.parse(row.sheet).rows, added).some(item => item.key === key && item.type)) throw Object.assign(Error('This row is no longer in the BCU. Refresh the page.'), { status: 409 });
    if (removed.includes(key) === !undo) return;
    putEdits.run(date, flight, JSON.stringify(added), JSON.stringify(undo ? removed.filter(item => item !== key) : [...removed, key]), by, now());
    bump.run(date, flight);
  });
  return {
    view,
    add(body, by) { add(body, by); return view(body.date, body.flight); },
    remove(body, by) { remove(body, by); return view(body.date, body.flight); },
    mark(body, by) { mark(body, by); return view(body.date, body.flight); },
    move(body, by) { move(body, by); return view(body.date, body.flight); },
    sent: db.transaction((date, flight, by) => { putSent.run(date, flight, now(), by); bump.run(date, flight); }),
    lastRead: () => db.prepare('SELECT slot FROM bcu_reads WHERE id=1').get()?.slot || '',
    setLastRead: slot => db.prepare('INSERT OR REPLACE INTO bcu_reads VALUES(1,?)').run(slot),
    known: id => Boolean(mail.get(id)),
    accept: db.transaction((id, received, subject, sheet) => {
      putSheet.run(sheet.date, sheet.flight, received, JSON.stringify(sheet));
      putMail.run(id, received, subject, '');
    }),
    fail: (id, received, subject, error) => putMail.run(id, received, subject, error)
  };
}

// ---- The mailbox ----

const header = (mail, name) => String((mail.payload?.headers || []).find(item => item.name.toLowerCase() === name)?.value || '');
function isBcu(mail) {
  const from = header(mail, 'from').trim().toLowerCase();
  return SENDERS.includes(from.match(/<([^<>]+)>\s*$/)?.[1] || from) && /\bBCU\b/i.test(header(mail, 'subject'));
}
function pdfParts(part, found = []) {
  if (part?.filename && (/\.pdf$/i.test(part.filename) || part.mimeType === 'application/pdf')) found.push(part);
  for (const child of part?.parts || []) pdfParts(child, found);
  return found;
}

/** The reading time that passed last, in Los Angeles: "2026-12-30 07". */
function readSlot(time) {
  const part = Object.fromEntries(LA_TIME.formatToParts(time).map(item => [item.type, item.value]));
  const day = `${part.year}-${part.month}-${part.day}`, hour = READ_HOURS.filter(item => item <= Number(part.hour)).pop();
  if (hour !== undefined) return `${day} ${String(hour).padStart(2, '0')}`;
  return `${new Date(Date.parse(day) - 86400000).toISOString().slice(0, 10)} ${READ_HOURS.at(-1)}`;
}

function createMailReader({ store, getClient, read = readSheet, log = console, now = Date.now }) {
  let running = null, asked = -Infinity, timer;
  /** One reading at a time; who asks meanwhile waits for the same one. */
  const poll = () => running ||= readMail().finally(() => { running = null; });
  async function readMail() {
    const { gmail, userId } = await getClient(), api = gmail.users.messages;
    const listed = await api.list({ userId, q: `from:(${SENDERS.join(' OR ')}) subject:BCU has:attachment newer_than:7d`, maxResults: 50 }, { timeout: 30000 });
    // Gmail lists the newest first; a correction must come after the email it corrects.
    for (const { id } of [...(listed.data.messages || [])].reverse()) {
      if (store.known(id)) continue;
      const { data: mail } = await api.get({ userId, id, format: 'full' }, { timeout: 30000 });
      if (!isBcu(mail)) continue;
      const received = Number(mail.internalDate), subject = header(mail, 'subject');
      let sheet, error = 'It has no PDF.';
      for (const part of pdfParts(mail.payload)) {
        // A failed download throws out of here and is tried again; an unreadable PDF is not.
        const data = part.body?.data || (await api.attachments.get({ userId, messageId: id, id: part.body.attachmentId }, { timeout: 30000 })).data.data;
        try { sheet = await read(Buffer.from(data, 'base64url'), { subject, received }); break; } catch (failure) { error = failure.message; }
      }
      if (sheet) store.accept(id, received, subject, sheet);
      else { store.fail(id, received, subject, error); log.error('BCU email could not be read:', subject, error); }
    }
  }
  /** Reads when a reading time has passed since the last one, also after a restart. A failed one is tried again. */
  async function readIfDue() {
    const slot = readSlot(now());
    if (store.lastRead() === slot) return;
    await poll();
    store.setLastRead(slot);
  }
  return {
    poll,
    readIfDue,
    /** The Refresh button of the page: an email that came since the last reading. At most once a minute. */
    async readNow() {
      if (now() - asked < 60000) return;
      asked = now();
      await poll();
    },
    start() {
      if (timer) return;
      const run = () => readIfDue().catch(error => log.error('BCU mail check failed; it is tried again:', error.message));
      run();
      // Only looks at the clock; the mailbox is read at READ_HOURS.
      timer = setInterval(run, 5 * 60000);
      timer.unref?.();
    },
    stop() { clearInterval(timer); timer = null; }
  };
}

// ---- Discord ----

/** Posts the sheet as it is saved now. Two taps at once are one message. */
function createSender({ store, channel, draw = sheet => require('./bcuImage').sheetPng(sheet) }) {
  const running = new Map();
  async function post(date, flight, by) {
    const { sheet } = store.view(date, flight);
    if (!date || !sheet) throw Object.assign(Error('This BCU was not found. Refresh the page.'), { status: 409 });
    const [, month, day] = date.split('-'), name = `BCU ${flight} ${day}${MONTHS[month - 1]}`;
    const attachment = await draw(sheet), target = await channel();
    await target.send({ content: `**${name}**`, files: [{ attachment, name: `${name.replace(/ /g, '-')}.png` }], allowedMentions: { parse: [] } });
    store.sent(date, flight, by);
  }
  return (date, flight, by) => {
    const key = `${date} ${flight}`;
    if (!running.has(key)) running.set(key, post(date, flight, by).finally(() => running.delete(key)));
    return running.get(key);
  };
}

// ---- The app's calls. /cbs-… is what every iPhone with LBS may use (desktopProtection.js). ----

function register(app, { store, reader, send }) {
  const by = req => String(req.desktopUser?.email || '').toLowerCase();
  const answer = run => async (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    try { res.json(await run(req)); } catch (error) {
      if (!error.status) console.error('BCU request failed:', error);
      res.status(error.status || 500).json({ error: error.status ? error.message : 'BCU is not available right now.' });
    }
  };
  app.get('/cbs-bcu', answer(async req => {
    // Without the mailbox the page still shows what is saved.
    if (req.query.check === '1') await reader.readNow().catch(error => console.error('BCU mail check failed:', error.message));
    return store.view(String(req.query.date || ''), String(req.query.flight || ''));
  }));
  app.post('/cbs-bcu/mark', answer(req => store.mark(req.body, by(req))));
  app.post('/cbs-bcu/move', answer(req => store.move(req.body, by(req))));
  app.post('/cbs-bcu/add', answer(req => store.add(req.body, by(req))));
  app.post('/cbs-bcu/remove', answer(req => store.remove(req.body, by(req))));
  app.post('/cbs-bcu/send', answer(async req => {
    const date = String(req.body?.date || ''), flight = String(req.body?.flight || '');
    try { await send(date, flight, by(req)); } catch (error) {
      if (error.status) throw error;
      console.error('BCU could not be sent to Discord:', error);
      throw Object.assign(Error('BCU could not be sent to Discord. Try again.'), { status: 502 });
    }
    return store.view(date, flight);
  }));
}

module.exports = { SENDERS, CHANNEL_ID, createSender, readItems, toLines, parseSheet, readSheet, findDate, createStore, createMailReader, readSlot, register };
