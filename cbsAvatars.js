'use strict';
// Profile photos for the people named in CBS Case Activity ("Updated by" values).
// CBS records a sign-in email or a display name such as "Nicholas Harto7800", so
// each employee is indexed by login/company/contact email, its local part, name and
// nickname. Mounted under /cbs-*, which desktopProtection limits to approved devices.
const MAX_NAMES = 60;
const keyOf = (value) => String(value || '').trim().toLowerCase().replace(/[._-]+/g, ' ').replace(/\s+/g, ' ');

function lookupAvatars(employees, names) {
  const db = employees.db;
  if (!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='employee_avatars'").get()) return {};
  const index = new Map();
  for (const employee of employees.get().employees || []) {
    if (employee.accountDisabled) continue;
    for (const value of [employee.loginId, employee.companyEmail, employee.email, employee.name, employee.nickname]) {
      if (!value) continue;
      const key = keyOf(value);
      if (key && !index.has(key)) index.set(key, employee.id);
      if (String(value).includes('@')) {
        const local = keyOf(String(value).split('@')[0]);
        if (local && !index.has(local)) index.set(local, employee.id);
      }
    }
  }
  const read = db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?');
  const avatars = {};
  for (const name of names) {
    const id = index.get(keyOf(name)) || (name.includes('@') ? index.get(keyOf(name.split('@')[0])) : undefined);
    const data = id && read.get(id)?.data;
    if (data && /^data:image\/(png|jpeg|webp);base64,/.test(data)) avatars[name] = data;
  }
  return avatars;
}

function registerCbsAvatars(app, { employees }) {
  app.get('/cbs-avatars', (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const names = [...new Set([].concat(req.query.who || []).map((value) => String(value).trim()).filter((value) => value && value.length <= 254))].slice(0, MAX_NAMES);
    try {
      res.json({ avatars: names.length ? lookupAvatars(employees, names) : {} });
    } catch (error) {
      console.error('CBS avatar lookup failed:', error.message);
      res.status(500).json({ error: 'Avatar lookup failed.' });
    }
  });
}

module.exports = { registerCbsAvatars, lookupAvatars };
