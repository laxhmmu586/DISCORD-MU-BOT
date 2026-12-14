'use strict';
// MUFC 2.3.0 hotfix 1 (web files only, published through the signed stable/2.3.0 feed).
//  - notes.html: load the bundled Firebase SDK + init like other pages, so DA / REPORT
//    links on the Notes page see the signed-in employee ("Sign in to MUFC first." fix).
//  - charge-form.js: Flight Date is pre-filled with the selected flight's date.
//  - flight-forms.css: taller rows for STANDBY LIST (13 mm, 15 rows still one page)
//    and Gate Bag (46 mm; 4 + 3 rows over the same two pages as before).
// Usage: node scripts/desktop-hotfix/2.3.0-1.cjs <2.3.0 app-source/web> <new output dir>
// Writes OUTPUT/web/{notes.html,charge-form.js,flight-forms.css} and OUTPUT/plan.json for publish.cjs.
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
function replaceOnce(text,from,to,label){
 const at=text.indexOf(from);assert(at>=0,label+': 2.3.0 text not found');
 assert.equal(text.indexOf(from,at+from.length),-1,label+': 2.3.0 text is not unique');
 return text.slice(0,at)+to+text.slice(at+from.length);
}
const EDITS={
 'notes.html':[['firebase',
  '<link rel="stylesheet" href="/notes.css">',
  '<link rel="stylesheet" href="/notes.css"><script defer src="/assets/firebase/firebase-app-compat.js"></script><script defer src="/assets/firebase/firebase-auth-compat.js"></script><script defer src="/__/firebase/init.js"></script>']],
 'flight-forms.css':[['row-height',
  '.flight-form-sheet[data-template="2"] td .flight-form-option { margin-block: .35mm; }',
  '.flight-form-sheet[data-template="2"] td .flight-form-option { margin-block: .35mm; }\n/* Taller handwriting rows (LAKE 2026-12-13): STANDBY LIST and Gate Bag. */\n.flight-form-sheet[data-template="2"] tbody tr { height: 13mm; }\n.flight-form-sheet[data-template="1"] tbody tr { height: 46mm; }']],
 'charge-form.js':[
  ['date-helper',
   " const input=(label,attrs='')=>'<input aria-label=\"'+esc(label)+'\" '+attrs+'>';",
   " const input=(label,attrs='')=>'<input aria-label=\"'+esc(label)+'\" '+attrs+'>';\n // Flight Date follows the selected flight (e.g. 13DEC26 -> 2026-12-13), like the briefing sheet.\n const flightIsoDate=()=>{const value=String(flightScope||'').split('|')[1]||'';if(/^\\d{4}-\\d{2}-\\d{2}$/.test(value))return value;const m=/^(\\d{2})([A-Z]{3})(\\d{2})$/.exec(value);const month=m?['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'].indexOf(m[2])+1:0;return month?'20'+m[3]+'-'+String(month).padStart(2,'0')+'-'+m[1]:'';};"],
  ['date-value',
   "input('Flight Date','type=\"date\"')",
   "input('Flight Date','type=\"date\" value=\"'+esc(flightIsoDate())+'\"')"],
 ],
};
function apply(web,out){
 const files=[];
 for(const [name,list] of Object.entries(EDITS)){
  let text=fs.readFileSync(path.join(web,name),'utf8');for(const [label,from,to] of list)text=replaceOnce(text,from,to,name+' '+label);
  fs.mkdirSync(path.join(out,'web'),{recursive:true});fs.writeFileSync(path.join(out,'web',name),text);files.push(name);
 }
 return files;
}
if(require.main===module){
 const [webArg,outArg]=process.argv.slice(2);assert(webArg&&outArg);
 const web=path.resolve(webArg),out=path.resolve(outArg);assert(!fs.existsSync(out),'Output must be new');
 assert(fs.readFileSync(path.join(web,'notes-online.js'))&&true,'Base must be 2.3.0 web');
 const files=apply(web,out);
 const plan={channel:'stable',coreVersion:'2.3.0',bundledRoot:web,sequence:2,keyId:'mufc-lax-20261210',validHours:167,hotfix:{id:'2.3.0-1-notes-signin-charge-date-form-rows',root:path.join(out,'web'),files}};
 fs.writeFileSync(path.join(out,'plan.json'),JSON.stringify(plan,null,2));console.log(JSON.stringify(plan,null,2));
}
module.exports={apply,EDITS};
