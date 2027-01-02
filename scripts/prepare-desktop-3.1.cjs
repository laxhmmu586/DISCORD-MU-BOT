'use strict';
// BASE_APP(MUFC 3.0.0, 3.1.0 to 3.1.8 app dir) OUTPUT(new dir) ASAR_MODULE RCEDIT_MODULE
// 3.1.9 = 3.0.0 + every page change of hotfix.cjs (Boarding panel included) + the new MUFC icon + the
// parser fix for passengers shown under a wrong boarding number (PR 2184). The parsers are Core files,
// so a hotfix cannot carry them. It also has the 3.1.4 hotfixes up to sequence 4: WARNING position, LBS case buttons and
// flight tracking off without a log folder. Core edits for the log folders are in
// desktop-3.0.0/core-folders.cjs, those for the Seat Request window in desktop-3.0.0/core-seats.cjs. From 3.1.x only these files change. Writes OUTPUT/release-app, OUTPUT/electron-builder.json and
// OUTPUT/verification.json; docs/desktop-3.0.0.md has the installer command.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict'), crypto = require('node:crypto');
const hotfix = require('./desktop-3.0.0/hotfix.cjs');
const VERSION = '3.1.9', BASE = '3.0.0', PREVIOUS = ['3.1.0', '3.1.1', '3.1.2', '3.1.3', '3.1.4', '3.1.5', '3.1.6', '3.1.7', '3.1.8'], CORE = require('./desktop-3.0.0/core-folders.cjs'), SEATS = require('./desktop-3.0.0/core-seats.cjs'), REPO = path.join(__dirname, '..'), ART = path.join(__dirname, 'desktop-3.0.0/assets');
// The 3.1.4 hotfixes: files that replace or join the pages, and edits of whole pages.
const PANEL = ['a1-boarding.css', 'a1-boarding.js', 'a1-glass-header.css', 'a1-tracking.css', 'a1-tracking.js', 'a1-seats.js', 'seat-requests.html', 'seat-requests.css', 'seat-requests.js'], HOTFIX = path.join(__dirname, 'desktop-3.0.0/hotfix');
const PAGES = { 'cbs.html': require('./desktop-3.0.0/hotfix/cbs-case-types.cjs').apply, 'index.html': require('./desktop-3.0.0/hotfix/flight-tracking.cjs').apply };
const SEAT_BUTTON = require('./desktop-3.0.0/hotfix/seat-button.cjs').apply; // on top of the 3.1.6 page
const OLD_ICON = 'MUFC-icon-2.0.9.ico', ICON = 'MUFC-icon-3.1.0.ico';
const COPIES = {
  'src/flight-context.js': path.join(REPO, 'flightContext.js'), 'legacy/syParser.js': path.join(REPO, 'syParser.js'),
  'assets/MUFC.png': path.join(ART, 'MUFC.png'), 'assets/MUFC-clean-v3.ico': path.join(ART, 'MUFC.ico'),
};
// Extracted app source of 3.0.0 or 3.1.x -> VERSION. Returns the files that may differ from it.
function apply(source, work) {
  const read = name => fs.readFileSync(path.join(source, name), 'utf8'), pkg = JSON.parse(read('package.json'));
  assert([BASE, ...PREVIOUS].includes(pkg.version), 'Base must be MUFC ' + [BASE, ...PREVIOUS].join(', '));
  let web = [], copies = COPIES;
  if (pkg.version === BASE) {
    const pages = path.join(work, 'pages');
    web = hotfix.build(path.join(source, 'web'), pages).files;
    fs.cpSync(path.join(pages, 'web'), path.join(source, 'web'), { recursive: true });
    fs.rmSync(pages, { recursive: true });
  } else copies = {};
  for (const [name, from] of Object.entries(copies)) { assert(fs.existsSync(path.join(source, name)), name + ': not in ' + pkg.version); fs.copyFileSync(from, path.join(source, name)); }
  for (const name of PANEL) fs.copyFileSync(path.join(HOTFIX, name), path.join(source, 'web', name));
  for (const [name, edit] of Object.entries(PAGES)) if (!['3.1.5', '3.1.6', '3.1.7', '3.1.8'].includes(pkg.version)) fs.writeFileSync(path.join(source, 'web', name), edit(read('web/' + name)));
  const seated = ['3.1.7', '3.1.8'].includes(pkg.version); // they have the button and the Core edits already
  if (!seated) fs.writeFileSync(path.join(source, 'web/index.html'), SEAT_BUTTON(read('web/index.html')));
  web = [...new Set([...web, ...PANEL, ...Object.keys(PAGES)])];
  if (pkg.version !== '3.1.6' && !seated) for (const name of CORE.FILES) fs.writeFileSync(path.join(source, name), CORE.apply(name, read(name)));
  for (const name of SEATS.FILES) if (!seated || name === 'src/server.js') fs.writeFileSync(path.join(source, name), SEATS.apply(name, read(name)));
  for (const [name, from] of Object.entries(SEATS.NEW)) fs.copyFileSync(from, path.join(source, name));
  // Each Core version reads its own signed update feed.
  const feed = read('update-config.json'), at = '/desktop-updates/stable/';
  assert.equal(feed.split(at + pkg.version + '/').length, 2, 'Update feed not found');
  fs.writeFileSync(path.join(source, 'update-config.json'), feed.replace(at + pkg.version + '/', at + VERSION + '/'));
  fs.writeFileSync(path.join(source, 'package.json'), JSON.stringify({ ...pkg, version: VERSION }, null, 2) + '\n');
  return [...web.map(name => 'web/' + name), ...Object.keys(copies), ...new Set([...CORE.FILES, ...SEATS.FILES, ...Object.keys(SEATS.NEW)]), 'update-config.json', 'package.json'];
}
const BUILDER = {
  appId: 'net.mufcapp.desktop', productName: 'MUFC', electronVersion: '44.5.1', publish: null,
  win: { target: [{ target: 'nsis', arch: ['x64'] }], icon: path.join(ART, 'MUFC.ico'), signAndEditExecutable: false },
  // The same guid as before: Setup replaces the installed MUFC.
  nsis: { guid: '5a6c7831-3468-5ffd-9b41-c0363ea00568', oneClick: false, perMachine: true, allowToChangeInstallationDirectory: true, runAfterFinish: false, installerIcon: path.join(ART, 'MUFC.ico'), uninstallerIcon: path.join(ART, 'MUFC.ico'), artifactName: `MUFC-Setup-${VERSION}.exe` },
};
async function main([baseArg, outArg, asarArg, rceditArg]) {
  assert(baseArg && outArg && asarArg && rceditArg, 'Usage: BASE_APP OUTPUT ASAR_MODULE RCEDIT_MODULE');
  const base = path.resolve(baseArg), out = path.resolve(outArg), asar = require(path.resolve(asarArg));
  assert(!fs.existsSync(out), 'Output must be new'); assert(!out.startsWith(base + path.sep));
  const release = path.join(out, 'release-app'), source = path.join(out, 'app-source');
  const archive = path.join(base, 'resources/app.asar'), target = path.join(release, 'resources/app.asar');
  fs.cpSync(base, release, { recursive: true });
  for (const name of fs.readdirSync(release)) if (/^Uninstall .*\.exe$/i.test(name)) fs.rmSync(path.join(release, name)); // Setup writes its own
  asar.extractAll(archive, source);
  const expected = apply(source, out);
  await asar.createPackage(source, target);
  const names = file => asar.listPackage(file).map(entry => entry.replace(/^[\\/]/, '')).filter(name => !asar.statFile(file, name).files);
  const before = new Set(names(archive)), after = names(target);
  assert.deepEqual([...before].filter(name => !after.includes(name)), [], 'Files are missing');
  const differs = after.filter(name => !before.has(name) || !asar.extractFile(archive, name).equals(asar.extractFile(target, name))).map(name => name.replace(/\\/g, '/'));
  assert.deepEqual(differs.filter(name => !expected.includes(name)), [], 'Unexpected changed files');
  // Shortcuts point to an icon file. It gets a new name, because Windows keeps showing the cached picture of
  // the old one; the old file stays (with the new picture) for shortcuts people made themselves.
  for (const name of [OLD_ICON, ICON]) fs.copyFileSync(path.join(ART, 'MUFC.ico'), path.join(release, name));
  const nsh = fs.readFileSync(path.join(source, 'assets/installer.nsh'), 'utf8');
  assert.equal(nsh.split(OLD_ICON).length, 3, 'installer.nsh: shortcut icon not found twice');
  fs.writeFileSync(path.join(out, 'installer.nsh'), nsh.replaceAll(OLD_ICON, ICON));
  const module = await import(require('node:url').pathToFileURL(require.resolve(path.resolve(rceditArg)))), rcedit = module.rcedit || module.default;
  for (let attempt = 1; ; attempt++) { // antivirus may still hold the freshly copied exe
    try { await rcedit(path.join(release, 'MUFC.exe'), { icon: path.join(ART, 'MUFC.ico'), 'file-version': VERSION, 'product-version': VERSION, 'version-string': { ProductName: 'MUFC', FileDescription: 'MUFC' } }); break; }
    catch (error) { if (attempt >= 5) throw error; await new Promise(resolve => setTimeout(resolve, 3000)); }
  }
  fs.writeFileSync(path.join(out, 'electron-builder.json'), JSON.stringify({ ...BUILDER, directories: { output: path.join(out, 'dist') }, nsis: { ...BUILDER.nsis, include: path.join(out, 'installer.nsh') } }, null, 2));
  const report = { version: VERSION, pages: hotfix.ID, changed: differs.sort(), archiveSha256: crypto.createHash('sha256').update(fs.readFileSync(target)).digest('hex') };
  fs.writeFileSync(path.join(out, 'verification.json'), JSON.stringify(report, null, 2)); console.log(JSON.stringify(report, null, 2));
}
if (require.main === module) main(process.argv.slice(2)).catch(error => { console.error(error); process.exitCode = 1; });
module.exports = { apply, VERSION };
