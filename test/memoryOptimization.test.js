const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const root = path.join(__dirname, '..');

test('googleLite offers the Google APIs the server uses', () => {
  const { google } = require('../googleLite');
  const auth = new google.auth.OAuth2('id', 'secret');
  assert.equal(typeof google.auth.GoogleAuth, 'function');
  assert.equal(typeof google.drive({ version: 'v3', auth }).files.list, 'function');
  assert.equal(typeof google.sheets({ version: 'v4', auth }).spreadsheets.values.get, 'function');
  assert.equal(typeof google.gmail({ version: 'v1', auth }).users.messages.send, 'function');
});

test('server modules do not load the full googleapis package', () => {
  const files = ['googleDrive.js', 'staffScheduleSheets.js', 'has/server/pbbDrive.js', 'has/server/approvalPush.js', 'has/server/firebaseDirectory.js'];
  for (const file of files) assert.doesNotMatch(fs.readFileSync(path.join(root, file), 'utf8'), /require\(['"]googleapis['"]\)/, file);
  const script = `require('./googleDrive');const {google}=require('./googleLite');google.gmail({version:'v1'});
    process.stdout.write(String(Object.keys(require.cache).some(f => /googleapis[\\\\/]build[\\\\/]src[\\\\/](?:index|googleapis)\\.js$/.test(f))));`;
  assert.equal(execFileSync(process.execPath, ['-e', script], { cwd: root, encoding: 'utf8' }), 'false');
});

test('the Discord client sweeps old cached messages', () => {
  assert.match(fs.readFileSync(path.join(root, 'index.js'), 'utf8'), /sweepers: \{ messages: \{ interval: 3600, lifetime: 1800 \} \}/);
});
