'use strict';
// Turns an extracted MUFC 2.3.0 app (plus its active 2.3.0 hotfix) into 3.0.0:
// A1 look (optical lake background, glass cards on the timeline, MUFC wordmark),
// the "Operations Overview" grid removed so the original glass timeline is back,
// and the new MUFC icon. Every text replacement asserts the exact 2.3.0 text.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict'), crypto = require('node:crypto');

function replaceOnce(text, from, to, label) {
  const at = text.indexOf(from); assert(at >= 0, label + ': 2.3.0 text not found');
  assert.equal(text.indexOf(from, at + from.length), -1, label + ': 2.3.0 text is not unique');
  return text.slice(0, at) + to + text.slice(at + from.length);
}
const sha256 = buffer => crypto.createHash('sha256').update(buffer).digest('hex');

// Files of the active signed 2.3.0 hotfix, checked against the hashes in its receipt.
function hotfixFiles(releaseDir) {
  const receipt = JSON.parse(fs.readFileSync(path.join(releaseDir, 'receipt.json'), 'utf8'));
  const manifest = JSON.parse(Buffer.from(receipt.envelope.payload, 'base64').toString('utf8'));
  assert.equal(manifest.coreVersion, '2.3.0', 'Hotfix must belong to Core 2.3.0');
  return manifest.hotfix.files.map(file => {
    assert(/^[a-z0-9][a-z0-9._/-]*$/i.test(file.path) && !file.path.includes('..'), 'Unexpected hotfix path ' + file.path);
    const data = fs.readFileSync(path.join(releaseDir, 'web', file.path));
    assert.equal(sha256(data), file.sha256, 'Hotfix file changed on disk: ' + file.path);
    return { path: 'web/' + file.path, data };
  });
}

const EDITS = {
  'web/index.html': [
    ['glass-v2', '<link rel="stylesheet" href="/desktop-glass-v2.css"><script defer src="/desktop-glass-v2.js"></script>', ''],
  ],
  'src/updates/core.cjs': [
    ['no-cert-pin', "  const pins=updater.config.coreCertificateThumbprints;\n  if(!Array.isArray(pins)||!pins.length||pins.some(p=>! /^[A-F0-9]{40,64}$/.test(p)))throw Error('Core installation locked: Windows signing certificate is not configured.');\n", ''],
    ['checksum-only', "  const check=`$ErrorActionPreference='Stop';Import-Module (Join-Path $PSHOME 'Modules\\\\Microsoft.PowerShell.Security\\\\Microsoft.PowerShell.Security.psd1') -Force;$file=${quote(item.file)};$sig=Get-AuthenticodeSignature -LiteralPath $file;if($sig.Status -ne 'Valid' -or $sig.SignatureType -ne 'Authenticode' -or @(${pins.map(quote).join(',')}) -notcontains $sig.SignerCertificate.Thumbprint){throw 'Untrusted Core publisher'};if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() -ne ${quote(item.release.sha256)}){throw 'Core checksum failed'};`;", "  // 3.0.0: no Windows certificate. The installer is trusted through the Ed25519-signed manifest's\n  // SHA-256, checked here and again by the helper right before it runs the EXE.\n  const check=`$ErrorActionPreference='Stop';$file=${quote(item.file)};if((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() -ne ${quote(item.release.sha256)}){throw 'Core checksum failed'};`;"],
  ],
  'src/desktop-html.js': [
    ['a1-look', '  return html.replace(/<head\\b[^>]*>/i, head => head + bootstrap);',
      "  html = html.replace(/<head\\b[^>]*>/i, head => head + bootstrap);\n"
      + "  // 3.0.0 look, last in <head> so it follows each page's own styles.\n"
      + "  const look = '<link rel=\"stylesheet\" href=\"/desktop-a1.css\"><script defer src=\"/desktop-a1.js\"></script>';\n"
      + "  return /<\\/head>/i.test(html) ? html.replace(/<\\/head>/i, look + '</head>') : html + look;"],
  ],
};
const RELEASE_KEY_ID = 'mufc-lax-20261221';
const ADDED = ['web/desktop-a1.css', 'web/desktop-a1.js', 'web/assets/a1/lake-background.webp', 'web/assets/a1/mufc-logo-light.png', 'web/assets/a1/frame-green.svg', 'web/assets/a1/frame-yellow.svg', 'web/assets/a1/frame-red.svg'];
const REPLACED = { 'assets/MUFC.png': 'assets/MUFC.png', 'assets/MUFC-clean-v3.ico': 'assets/MUFC.ico' };

function apply(source, hotfixDir) {
  const file = name => path.join(source, name);
  assert.equal(JSON.parse(fs.readFileSync(file('package.json'), 'utf8')).version, '2.3.0', 'Base must be MUFC 2.3.0');
  const changed = new Set();
  if (hotfixDir) for (const item of hotfixFiles(hotfixDir)) { fs.writeFileSync(file(item.path), item.data); changed.add(item.path); }
  for (const [name, list] of Object.entries(EDITS)) {
    let text = fs.readFileSync(file(name), 'utf8');
    // Some 2.3.0 files use CRLF; match the file's own line endings.
    const eol = value => text.includes('\r\n') ? value.replace(/\r?\n/g, '\r\n') : value;
    for (const [label, from, to] of list) text = replaceOnce(text, eol(from), eol(to), name + ' ' + label);
    fs.writeFileSync(file(name), text); changed.add(name);
  }
  for (const name of ADDED) {
    assert(!fs.existsSync(file(name)), name + ' already exists in 2.3.0');
    fs.mkdirSync(path.dirname(file(name)), { recursive: true });
    fs.copyFileSync(path.join(__dirname, name), file(name));
  }
  // Update trust: only the 3.0.0 release key (generated 2026-12-21, kept outside the repo) and no
  // Windows certificate pin. 2.3.0's keys whose private halves are gone are dropped.
  const configFile = file('update-config.json'), config = JSON.parse(fs.readFileSync(configFile, 'utf8'));
  assert(config.keys && Array.isArray(config.coreCertificateThumbprints), 'update-config.json: 2.3.0 trust settings not found');
  config.keys = { [RELEASE_KEY_ID]: fs.readFileSync(path.join(__dirname, 'release-key-20261221.pub.pem'), 'utf8').replace(/\r\n/g, '\n') };
  config.coreCertificateThumbprints = [];
  fs.writeFileSync(configFile, JSON.stringify(config, null, 2)); changed.add('update-config.json');
  for (const [target, from] of Object.entries(REPLACED)) { assert(fs.existsSync(file(target))); fs.copyFileSync(path.join(__dirname, from), file(target)); changed.add(target); }
  return { changed: [...changed], added: ADDED.slice() };
}
module.exports = { apply, hotfixFiles, RELEASE_KEY_ID };
