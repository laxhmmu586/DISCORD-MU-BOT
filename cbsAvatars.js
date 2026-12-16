'use strict';
// Profile photos and display names for the people named in CBS Case Activity ("Updated by" values).
// CBS records a sign-in email or a display name such as "Nicholas Harto7800", so
// each employee is indexed by login/company/contact email, its local part, name and
// nickname. Mounted under /cbs-*, which desktopProtection limits to approved devices.
const MAX_NAMES = 60;
const keyOf = (value) => String(value || '').trim().toLowerCase().replace(/[._-]+/g, ' ').replace(/\s+/g, ' ');

// Names are the preferred name (nickname), or the full name when none is set.
function lookupPeople(employees, names) {
  const db = employees.db;
  const index = new Map();
  for (const employee of employees.get().employees || []) {
    if (employee.accountDisabled) continue;
    for (const value of [employee.loginId, employee.companyEmail, employee.email, employee.name, employee.nickname]) {
      if (!value) continue;
      const key = keyOf(value);
      if (key && !index.has(key)) index.set(key, employee);
      if (String(value).includes('@')) {
        const local = keyOf(String(value).split('@')[0]);
        if (local && !index.has(local)) index.set(local, employee);
      }
    }
  }
  const hasAvatars = db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='employee_avatars'").get();
  const read = hasAvatars && db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?');
  const avatars = {}, displayNames = {};
  for (const name of names) {
    const employee = index.get(keyOf(name)) || (name.includes('@') ? index.get(keyOf(name.split('@')[0])) : undefined);
    if (!employee) continue;
    const displayName = String(employee.nickname || '').trim() || String(employee.name || '').trim();
    if (displayName) displayNames[name] = displayName;
    const data = read && read.get(employee.id)?.data;
    if (data && /^data:image\/(png|jpeg|webp);base64,/.test(data)) avatars[name] = data;
  }
  return { avatars, names: displayNames };
}

function registerCbsAvatars(app, { employees }) {
  app.get('/cbs-avatars', (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const names = [...new Set([].concat(req.query.who || []).map((value) => String(value).trim()).filter((value) => value && value.length <= 254))].slice(0, MAX_NAMES);
    try {
      res.json(names.length ? lookupPeople(employees, names) : { avatars: {}, names: {} });
    } catch (error) {
      console.error('CBS avatar lookup failed:', error.message);
      res.status(500).json({ error: 'Avatar lookup failed.' });
    }
  });
}

module.exports = { registerCbsAvatars, lookupPeople };
