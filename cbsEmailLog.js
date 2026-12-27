'use strict';
// Real send results for CBS case emails, shown in Case Activity's Emails tab.
// Kept beside the cases in cbs.db, not inside the case's own history, so a send
// result can never change a case's status or Case Progress.
// A case is identified by row number plus submittedAt, in case a row number is reused.
const text = (value, max) => String(value || '').trim().slice(0, max);

const CREATED_TITLE = 'Case Created Confirmation';
const SHIPPING_TITLES = {
  'ADC - All Day Courier':'Shipping - ADC Delivery',
  'MBI DELIVERY':'Shipping - MBI Delivery',
  'FedEx Delivery':'Shipping - FedEx Delivery',
  'Pick Up at Airport':'Shipping - Pick Up at Airport',
  'Passenger Pay for Shipping':'Shipping - Passenger Pay for Shipping'
};

function titleFor(event = {}) {
  if (event.key === 'email') return event.title || '';
  if (event.key === 'worldtracer') return 'WorldTracer File Number';
  if (event.key === 'requested_bags') return 'Requested Bags';
  if (event.key === 'lost') return 'Lost Baggage - Case Closed';
  if (event.key === 'final_destination') return 'Final Destination make Report';
  if (event.key === 'shipping') return SHIPPING_TITLES[new Map(event.fields || []).get('Shipping Method')] || '';
  return '';
}

function ensure(db) {
  db.exec(`CREATE TABLE IF NOT EXISTS cbs_email_log(id INTEGER PRIMARY KEY,row_no INTEGER NOT NULL,submitted_at TEXT NOT NULL,event_at TEXT NOT NULL,title TEXT NOT NULL,recipient TEXT NOT NULL,actor TEXT NOT NULL,error TEXT NOT NULL,at TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS cbs_email_log_row ON cbs_email_log(row_no)`);
}

function record(db, entry = {}, now = new Date()) {
  const rowNumber = Number(entry.rowNumber);
  const title = text(entry.title, 160);
  if (!Number.isInteger(rowNumber) || rowNumber < 2 || !title) return false;
  ensure(db);
  // Same three-year retention as the cases themselves.
  const cutoff = new Date(now);
  cutoff.setUTCFullYear(cutoff.getUTCFullYear() - 3);
  db.prepare('DELETE FROM cbs_email_log WHERE at<?').run(cutoff.toISOString());
  db.prepare('INSERT INTO cbs_email_log(row_no,submitted_at,event_at,title,recipient,actor,error,at) VALUES(?,?,?,?,?,?,?,?)')
    .run(rowNumber, text(entry.submittedAt, 40), text(entry.eventAt, 40), title, text(entry.to, 320), text(entry.by, 160), text(entry.error, 500), now.toISOString());
  return true;
}

function attach(db, rows = []) {
  if (!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='cbs_email_log'").get()) return rows;
  const byCase = new Map();
  for (const item of db.prepare('SELECT * FROM cbs_email_log ORDER BY id').all()) {
    const key = `${item.row_no}|${item.submitted_at}`;
    if (!byCase.has(key)) byCase.set(key, []);
    byCase.get(key).push({ title:item.title, eventAt:item.event_at, to:item.recipient, by:item.actor, sent:!item.error, error:item.error, at:item.at });
  }
  return rows.map((row) => {
    const emailLog = byCase.get(`${row.rowNumber}|${text(row.submittedAt, 40)}`);
    return emailLog ? { ...row, emailLog } : row;
  });
}

module.exports = { CREATED_TITLE, titleFor, record, attach };
