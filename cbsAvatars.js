'use strict';
// Profile photos and display names for the people named in CBS Case Activity ("Updated by" values).
// CBS records a sign-in email or a display name such as "Nicholas Harto7800", so
// each employee is indexed by login/company/contact email, its local part, name and
// nickname. Mounted under /cbs-*, which desktopProtection limits to approved devices.
const MAX_NAMES = 60;
const keyOf = (value) => String(value || '').trim().toLowerCase().replace(/[._-]+/g, ' ').replace(/\s+/g, ' ');

// Photos of @mu.com logins (they have no employee profile), by email and by its local part.
function externalAvatars(db, employees) {
  const photos = new Map();
  if (!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='external_avatars'").get()) return photos;
  const disabled = new Set(employees.filter((row) => row.accountDisabled).flatMap((row) => [row.loginId, row.companyEmail, row.email]).filter(Boolean).map(keyOf));
  for (const { email, data } of db.prepare('SELECT email, data FROM external_avatars').all()) {
    if (disabled.has(keyOf(email))) continue;
    photos.set(keyOf(email), data);
    const local = keyOf(email.split('@')[0]);
    if (!photos.has(local)) photos.set(local, data);
  }
  return photos;
}

// The full name behind each login, email or full name. Nicknames are left out, because two
// employees can share one; a value that fits two different people gives no full name.
function fullNamesOf(employees, names) {
  const index = new Map();
  for (const employee of employees) {
    const fullName = String(employee.name || '').trim();
    if (employee.accountDisabled || !fullName) continue;
    for (const value of [employee.loginId, employee.companyEmail, employee.email, fullName]) {
      if (!value) continue;
      for (const key of [keyOf(value), String(value).includes('@') ? keyOf(String(value).split('@')[0]) : '']) {
        if (key) index.set(key, (index.get(key) || new Set()).add(fullName));
      }
    }
  }
  const found = {};
  for (const name of names) {
    const matches = index.get(keyOf(name));
    if (matches?.size === 1) [found[name]] = matches;
  }
  return found;
}

// Names are the preferred name (nickname), or the full name when none is set: for display only.
// To tell whether two values are the same person, compare fullNames.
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
  const external = externalAvatars(db, employees.get().employees || []);
  for (const name of names) {
    const own = external.get(keyOf(name));
    if (own && name.includes('@')) avatars[name] = own;
    const employee = index.get(keyOf(name)) || (name.includes('@') ? index.get(keyOf(name.split('@')[0])) : undefined);
    if (!employee) {
      if (own) avatars[name] = own;
      continue;
    }
    const displayName = String(employee.nickname || '').trim() || String(employee.name || '').trim();
    if (displayName) displayNames[name] = displayName;
    const data = read && read.get(employee.id)?.data;
    if (avatars[name]) continue;
    if (data && /^data:image\/(png|jpeg|webp);base64,/.test(data)) avatars[name] = data;
    else {
      const linked = [employee.loginId, employee.companyEmail, employee.email].map((value) => value && external.get(keyOf(value))).find(Boolean);
      if (linked) avatars[name] = linked;
    }
  }
  return { avatars, names: displayNames, fullNames: fullNamesOf(employees.get().employees || [], names) };
}

function registerCbsAvatars(app, { employees }) {
  app.get('/cbs-avatars', (req, res) => {
    res.set('Cache-Control', 'private, no-store');
    const names = [...new Set([].concat(req.query.who || []).map((value) => String(value).trim()).filter((value) => value && value.length <= 254))].slice(0, MAX_NAMES);
    try {
      res.json(names.length ? lookupPeople(employees, names) : { avatars: {}, names: {}, fullNames: {} });
    } catch (error) {
      console.error('CBS avatar lookup failed:', error.message);
      res.status(500).json({ error: 'Avatar lookup failed.' });
    }
  });
}

module.exports = { registerCbsAvatars, lookupPeople };
