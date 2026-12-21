'use strict';
const test = require('node:test'), assert = require('node:assert/strict');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const { apply, RELEASE_KEY_ID } = require('../scripts/desktop-3.0.0/patch.cjs');
// Real 2.3.0 update files, so the trust edits are checked against the exact shipped text.
const CORE_230 = fs.readFileSync(path.join(__dirname, 'fixtures/desktop-2.3.0/core.cjs'), 'utf8');
const CONFIG_230 = fs.readFileSync(path.join(__dirname, 'fixtures/desktop-2.3.0/update-config.json'), 'utf8');

// Smallest 2.3.0 tree holding the exact text the 3.0.0 patch replaces.
function fakeSource() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mufc300-'));
  const write = (name, text) => { fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true }); fs.writeFileSync(path.join(dir, name), text); };
  write('package.json', JSON.stringify({ name: 'mufc-desktop', version: '2.3.0' }));
  write('web/index.html', '<head><link rel="stylesheet" href="/desktop-stability.css"><link rel="stylesheet" href="/desktop-glass-v2.css"><script defer src="/desktop-glass-v2.js"></script></head><div class="timeline"></div>');
  write('src/desktop-html.js', "function desktopHtml(html){const bootstrap='<x>';\n  return html.replace(/<head\\b[^>]*>/i, head => head + bootstrap);\n}\nmodule.exports={desktopHtml};");
  write('src/updates/core.cjs', CORE_230); write('update-config.json', CONFIG_230);
  write('assets/MUFC.png', 'old'); write('assets/MUFC-clean-v3.ico', 'old');
  return dir;
}

test('3.0.0 patch drops the square grid, loads the A1 look last and swaps the icon', () => {
  const dir = fakeSource();
  const result = apply(dir);
  assert.deepEqual(result.changed.sort(), ['assets/MUFC-clean-v3.ico', 'assets/MUFC.png', 'src/desktop-html.js', 'src/updates/core.cjs', 'update-config.json', 'web/index.html']);
  const index = fs.readFileSync(path.join(dir, 'web/index.html'), 'utf8');
  assert(!index.includes('desktop-glass-v2'));
  for (const name of result.added) assert(fs.existsSync(path.join(dir, name)), name);
  delete require.cache[path.join(dir, 'src/desktop-html.js')];
  const { desktopHtml } = require(path.join(dir, 'src/desktop-html.js'));
  const html = desktopHtml('<html><head><title>t</title><link rel="stylesheet" href="/page.css"></head><body></body></html>');
  assert.match(html, /page\.css"><link rel="stylesheet" href="\/desktop-a1\.css"><script defer src="\/desktop-a1\.js"><\/script><\/head>/);
  assert.notEqual(fs.readFileSync(path.join(dir, 'assets/MUFC.png'), 'utf8'), 'old');
});

test('3.0.0 trusts only its own release key and checks Core installers by signed checksum', () => {
  const dir = fakeSource();
  apply(dir);
  const config = JSON.parse(fs.readFileSync(path.join(dir, 'update-config.json'), 'utf8'));
  assert.deepEqual(Object.keys(config.keys), [RELEASE_KEY_ID]);
  assert.match(config.keys[RELEASE_KEY_ID], /^-----BEGIN PUBLIC KEY-----\n[A-Za-z0-9+/=]+\n-----END PUBLIC KEY-----\n$/);
  assert.deepEqual(config.coreCertificateThumbprints, []);
  assert.deepEqual(config.sources, ['https://api.mufcapp.net/desktop-updates/stable/2.3.0/']);
  const core = fs.readFileSync(path.join(dir, 'src/updates/core.cjs'), 'utf8');
  assert(!core.includes('Get-AuthenticodeSignature') && !core.includes('coreCertificateThumbprints'));
  assert.match(core, /Get-FileHash -LiteralPath \$file -Algorithm SHA256/);
  assert.match(core, /verifyEnvelope\(item\.envelope\)/);
});

test('3.0.0 patch refuses anything but 2.3.0', () => {
  const dir = fakeSource();
  fs.writeFileSync(path.join(dir, 'package.json'), JSON.stringify({ version: '2.2.8' }));
  assert.throws(() => apply(dir), /Base must be MUFC 2.3.0/);
});
