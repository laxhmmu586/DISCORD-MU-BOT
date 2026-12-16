'use strict';
// Next full desktop version after 2.3.0: give a page hotfix more time to prove itself,
// and accept signed manifests that stay valid for three months instead of seven days.
// Core-only code, so it cannot ship as a hotfix. Run on the app source before packaging:
//   node scripts/desktop-updates/relax-update-limits.cjs <integration.cjs> <desktop-update.js> <updater.cjs>
// 2.3.0 allowed 30 s in total, including page switches, and one timeout blocked the release for good.
const fs=require('node:fs');
const replace=(source,from,to)=>{
  if(source.split(from).length!==2)throw Error('Expected exactly one match: '+from.slice(0,90));
  return source.replace(from,()=>to);
};
const edit=(file,changes)=>{
  const raw=fs.readFileSync(file,'utf8'),crlf=raw.includes('\r\n');
  let source=raw.replace(/\r\n/g,'\n');
  for(const [from,to] of changes)source=replace(source,from,to);
  fs.writeFileSync(file,crlf?source.replace(/\n/g,'\r\n'):source);
};
const [integration,renderer,updater]=process.argv.slice(2);
if(!updater)throw Error('Usage: relax-update-limits.cjs <integration.cjs> <desktop-update.js> <updater.cjs>');

edit(integration,[
  ["clearTimeout(watchdog);watchdog=setTimeout(()=>rollback('Hotfix health check timed out'),30000);watchdog.unref();",
   "healthDeadline=Date.now()+HEALTH_TOTAL_MS;watchHealth();"],
  ["  async function rollback(reason){if(!updater.state.pending)return;await updater.rollback(reason);",
   `  // Every page gets HEALTH_PAGE_MS, so switching pages restarts the wait, up to HEALTH_TOTAL_MS.
  function watchHealth(){
    clearTimeout(watchdog);
    watchdog=setTimeout(()=>rollback('Hotfix health check timed out',true),Math.max(0,Math.min(HEALTH_PAGE_MS,healthDeadline-Date.now())));watchdog.unref();
  }
  async function rollback(reason,retry=false){if(!updater.state.pending)return;clearTimeout(watchdog);await updater.rollback(reason,retry);`],
  ["      window.webContents.on('render-process-gone'",
   "      window.webContents.on('did-navigate',()=>{if(updater.state.pending)watchHealth();});\n      window.webContents.on('render-process-gone'"],
  ["async function create({","const HEALTH_PAGE_MS=90000,HEALTH_TOTAL_MS=300000;\nasync function create({"],
  [",watchdog,",",watchdog,healthDeadline=0,"]
]);
edit(renderer,[["  setTimeout(()=>clearInterval(health),30000);","  // Core decides when to give up (90 s per page, 5 min in total).\n  setTimeout(()=>clearInterval(health),300000);"]]);
edit(updater,[
  ['manifest.expiresAt - manifest.issuedAt <= 7*86400000','manifest.expiresAt - manifest.issuedAt <= 93*86400000'],
  ["await this.rollback('Interrupted update activation');","await this.rollback('Interrupted update activation',true);"],
  ["  async rollback(reason) {\n    const failed=this.state.active;\n    if(failed)this.state.blocked=",
   `  // retry: the page never proved itself (slow network, MUFC closed) but did not crash either.
  // Offer the same release again at a later check and block it only after the third attempt.
  async rollback(reason,retry=false) {
    const failed=this.state.active,attempts=(this.state.attempts?.[failed]||0)+1;
    if(failed)this.state.attempts={[failed]:attempts};
    if(failed&&(!retry||attempts>=3))this.state.blocked=`],
]);
console.log('Relaxed the hotfix health check and manifest validity.');
