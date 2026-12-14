// BASE_APP(MUFC 2.2.8 install dir) OUTPUT VERSION(2.3.0) ASAR_MODULE
// Writes OUTPUT/release-app with a patched resources/app.asar (only Notes changes) and
// OUTPUT/verification.json. Signing and the NSIS installer use the existing release steps.
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),crypto=require('node:crypto');
(async()=>{
 const [baseArg,outArg,version,asarArg]=process.argv.slice(2);assert(baseArg&&outArg&&asarArg&&/^\d+\.\d+\.\d+$/.test(version));
 const base=path.resolve(baseArg),out=path.resolve(outArg),asar=require(path.resolve(asarArg));assert(!fs.existsSync(out));assert(!out.startsWith(base+path.sep));
 const release=path.join(out,'release-app'),source=path.join(out,'app-source'),archive=path.join(base,'resources/app.asar');
 fs.cpSync(base,release,{recursive:true});asar.extractAll(archive,source);
 const result=require('./desktop-notes/patch.cjs').apply(source);
 // Each Core version reads its own signed update feed, so 2.2.8 clients keep theirs.
 const feed=path.join(source,'update-config.json'),feedText=fs.readFileSync(feed,'utf8');
 assert.equal(feedText.split('/desktop-updates/stable/2.2.8/').length,2,'2.2.8 update feed not found');
 fs.writeFileSync(feed,feedText.replace('/desktop-updates/stable/2.2.8/','/desktop-updates/stable/'+version+'/'));result.changed.push('update-config.json');
 const pkg=path.join(source,'package.json');fs.writeFileSync(pkg,JSON.stringify({...JSON.parse(fs.readFileSync(pkg,'utf8')),version},null,2)+'\n');
 const target=path.join(release,'resources/app.asar');await asar.createPackage(source,target);
 const changed=[];for(const entry of asar.listPackage(archive)){const name=entry.replace(/^[\\/]/,'');if(asar.statFile(archive,name).files)continue;if(!asar.extractFile(archive,name).equals(asar.extractFile(target,name)))changed.push(name.replace(/\\/g,'/'));}
 assert.deepEqual(changed.sort(),result.changed.slice().sort(),'Only Notes files may change');
 const manifest={version,changed,added:result.added,archiveSha256:crypto.createHash('sha256').update(fs.readFileSync(target)).digest('hex')};
 fs.writeFileSync(path.join(out,'verification.json'),JSON.stringify(manifest,null,2));console.log(JSON.stringify(manifest,null,2));
})().catch(error=>{console.error(error);process.exitCode=1;});
