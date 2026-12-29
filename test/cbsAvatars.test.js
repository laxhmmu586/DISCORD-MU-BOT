'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { DatabaseSync } = require('node:sqlite');
const { lookupPeople } = require('../cbsAvatars');
const lookupAvatars = (employees, names) => lookupPeople(employees, names).avatars;

const photo = (n) => `data:image/jpeg;base64,${Buffer.from('photo-' + n).toString('base64')}`;
function fixture() {
  const db = new DatabaseSync(':memory:');
  db.exec('CREATE TABLE employee_avatars(employee_id TEXT PRIMARY KEY,data TEXT NOT NULL)');
  const insert = db.prepare('INSERT INTO employee_avatars VALUES(?,?)');
  insert.run('e1', photo(1));
  insert.run('e2', photo(2));
  insert.run('e3', photo(3));
  insert.run('e4', 'javascript:alert(1)');
  const rows = [
    { id: 'e1', name: 'Nicholas Harto', loginId: 'nicholas.harto7800@example.com' },
    { id: 'e2', name: 'Lake Admin', nickname: 'Lake' },
    { id: 'e3', name: 'Gone Person', loginId: 'gone@example.com', accountDisabled: true },
    { id: 'e4', name: 'Bad Photo' },
  ];
  return { db, get: () => ({ employees: rows }) };
}

test('CBS avatars match emails, display names and nicknames', () => {
  const avatars = lookupAvatars(fixture(), ['nicholas.harto7800@example.com', 'Nicholas Harto7800', 'Lake', 'nobody@example.com']);
  assert.equal(avatars['nicholas.harto7800@example.com'], photo(1));
  assert.equal(avatars['Nicholas Harto7800'], photo(1));
  assert.equal(avatars.Lake, photo(2));
  assert.equal(avatars['nobody@example.com'], undefined);
});

test('CBS avatars skip disabled accounts and non-image data', () => {
  const avatars = lookupAvatars(fixture(), ['gone@example.com', 'Bad Photo']);
  assert.deepEqual(avatars, {});
});

test('CBS names prefer the preferred name and fall back to the full name', () => {
  const { names } = lookupPeople(fixture(), ['nicholas.harto7800@example.com', 'Nicholas Harto7800', 'Lake Admin', 'gone@example.com', 'nobody@example.com']);
  assert.deepEqual(names, { 'nicholas.harto7800@example.com': 'Nicholas Harto', 'Nicholas Harto7800': 'Nicholas Harto', 'Lake Admin': 'Lake' });
});

test('CBS names work before any photo has been uploaded', () => {
  const employees = { db: new DatabaseSync(':memory:'), get: () => ({ employees: [{ id: 'e1', name: 'Full Name', nickname: ' ' }] }) };
  assert.deepEqual(lookupPeople(employees, ['Full Name']), { avatars: {}, names: { 'Full Name': 'Full Name' }, fullNames: { 'Full Name': 'Full Name' } });
});

test('CBS full names tell apart two employees with the same nickname', () => {
  const employees = { db: new DatabaseSync(':memory:'), get: () => ({ employees: [
    { id: 'e1', name: 'Samuel Lee', nickname: 'Sam', loginId: 'samuel.lee12@example.com' },
    { id: 'e2', name: 'Samantha Wu', nickname: 'Sam', loginId: 'samantha.wu34@example.com' },
  ] }) };
  const { names, fullNames } = lookupPeople(employees, ['Samuel Lee12', 'Samuel Lee', 'Samantha Wu34', 'Sam']);
  assert.equal(names['Samuel Lee12'], names['Samantha Wu34']);
  assert.deepEqual(fullNames, { 'Samuel Lee12': 'Samuel Lee', 'Samuel Lee': 'Samuel Lee', 'Samantha Wu34': 'Samantha Wu' });
});

test('CBS full names leave out a login name that two employees share', () => {
  const employees = { db: new DatabaseSync(':memory:'), get: () => ({ employees: [
    { id: 'e1', name: 'Samuel Lee', loginId: 'sam@example.com' },
    { id: 'e2', name: 'Samantha Wu', loginId: 'sam@example.org' },
  ] }) };
  assert.deepEqual(lookupPeople(employees, ['Sam', 'sam@example.org']).fullNames, { 'sam@example.org': 'Samantha Wu' });
});
