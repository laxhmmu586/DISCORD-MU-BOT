// BASE_APP(MUFC 2.3.0 install dir) OUTPUT VERSION(3.0.0) ASAR_MODULE [HOTFIX_RELEASE_DIR] [RCEDIT_MODULE]
// Writes OUTPUT/release-app (patched app.asar, new MUFC icon on MUFC.exe and the installer)
// and OUTPUT/verification.json. Signing and the NSIS installer use the existing release steps.
// HOTFIX_RELEASE_DIR is the active 2.3.0 hotfix, e.g.
//   %APPDATA%\MUFC\updates\2.3.0\releases\2.3.0-10-cbs-preferred-names
// so 3.0.0 ships with everything 2.3.0 users already have.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict'), crypto = require('node:crypto');
(async () => {
  const [baseArg, outArg, version, asarArg, hotfixArg, rceditArg] = process.argv.slice(2);
  assert(baseArg && outArg && asarArg && /^\d+\.\d+\.\d+$/.test(version), 'Usage: BASE_APP OUTPUT VERSION ASAR_MODULE [HOTFIX_RELEASE_DIR] [RCEDIT_MODULE]');
  const base = path.resolve(baseArg), out = path.resolve(outArg), asar = require(path.resolve(asarArg));
  assert(!fs.existsSync(out), 'Output must be new'); assert(!out.startsWith(base + path.sep));
  const release = path.join(out, 'release-app'), source = path.join(out, 'app-source'), archive = path.join(base, 'resources/app.asar');
  fs.cpSync(base, release, { recursive: true }); asar.extractAll(archive, source);
  const result = require('./desktop-3.0.0/patch.cjs').apply(source, hotfixArg && path.resolve(hotfixArg));
  // Each Core version reads its own signed update feed.
  const feed = path.join(source, 'update-config.json'), feedText = fs.readFileSync(feed, 'utf8');
  assert.equal(feedText.split('/desktop-updates/stable/2.3.0/').length, 2, '2.3.0 update feed not found');
  fs.writeFileSync(feed, feedText.replace('/desktop-updates/stable/2.3.0/', '/desktop-updates/stable/' + version + '/')); if (!result.changed.includes('update-config.json')) result.changed.push('update-config.json');
  // First Core after 2.3.0: 93-day signed manifests and a more patient hotfix health check.
  require('node:child_process').execFileSync(process.execPath, [path.join(__dirname, 'desktop-updates/relax-update-limits.cjs'),
    path.join(source, 'src/updates/integration.cjs'), path.join(source, 'web/desktop-update.js'), path.join(source, 'src/updates/updater.cjs')], { stdio: 'inherit' });
  result.changed.push('src/updates/integration.cjs', 'web/desktop-update.js', 'src/updates/updater.cjs');
  const pkg = path.join(source, 'package.json');
  fs.writeFileSync(pkg, JSON.stringify({ ...JSON.parse(fs.readFileSync(pkg, 'utf8')), version }, null, 2) + '\n'); result.changed.push('package.json');
  const target = path.join(release, 'resources/app.asar'); await asar.createPackage(source, target);
  const changed = [], before = new Set();
  for (const entry of asar.listPackage(archive)) {
    const name = entry.replace(/^[\\/]/, ''); if (asar.statFile(archive, name).files) continue; before.add(name.replace(/\\/g, '/'));
    if (!asar.extractFile(archive, name).equals(asar.extractFile(target, name))) changed.push(name.replace(/\\/g, '/'));
  }
  assert.deepEqual(changed.sort(), result.changed.slice().sort(), 'Unexpected changed files');
  const added = fs.readdirSync(source, { recursive: true, withFileTypes: true }).filter(entry => entry.isFile())
    .map(entry => path.relative(source, path.join(entry.parentPath || entry.path, entry.name)).replace(/\\/g, '/')).filter(name => !before.has(name));
  assert.deepEqual(added.sort(), result.added.slice().sort(), 'Unexpected added files');
  // Window/taskbar icon of the program itself and of the installer.
  const icon = path.join(__dirname, 'desktop-3.0.0/assets/MUFC.ico');
  fs.copyFileSync(icon, path.join(release, 'MUFC-icon-2.0.9.ico'));
  if (rceditArg) {
    const rcedit = require(path.resolve(rceditArg)); const edit = rcedit.rcedit || rcedit;
    // Antivirus may still hold the freshly copied exe; retry a few times.
    for (let attempt = 1; ; attempt++) {
      try { await edit(path.join(release, 'MUFC.exe'), { icon, 'file-version': version, 'product-version': version, 'version-string': { ProductName: 'MUFC', FileDescription: 'MUFC' } }); break; }
      catch (error) { if (attempt >= 5) throw error; await new Promise(resolve => setTimeout(resolve, 3000)); }
    }
  }
  const manifest = { version, changed, added, exeIcon: Boolean(rceditArg), archiveSha256: crypto.createHash('sha256').update(fs.readFileSync(target)).digest('hex') };
  fs.writeFileSync(path.join(out, 'verification.json'), JSON.stringify(manifest, null, 2)); console.log(JSON.stringify(manifest, null, 2));
})().catch(error => { console.error(error); process.exitCode = 1; });
