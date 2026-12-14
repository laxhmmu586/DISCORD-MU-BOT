'use strict';
// Applies the 2.3.0 Notes change to an extracted MUFC 2.2.8 app source tree.
// Only the Notes page changes; every replacement asserts the exact 2.2.8 text.
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
function replaceOnce(text,from,to,label){
 const at=text.indexOf(from);assert(at>=0,label+': 2.2.8 text not found');
 assert.equal(text.indexOf(from,at+from.length),-1,label+': 2.2.8 text is not unique');
 return text.slice(0,at)+to+text.slice(at+from.length);
}
const EDITS={
 'web/notes.html':[
  ['script','<script defer src="/notes.js"></script>','<script defer src="/notes-online.js"></script><script defer src="/notes.js"></script>'],
  ['save-label','<button id="save" hidden>Save for next release</button>','<button id="save" hidden>Save</button>'],
 ],
 'web/notes.js':[
  ['load',"try{const state=await window.mufcDesktop.notes();book=state.notebook;canEdit=state.canEdit;\n $('#access').textContent=canEdit?'AUTHOR MODE':'READ ONLY · OFFLINE';",
   "try{const state=await NotesOnline.load();book=state.notebook;canEdit=state.canEdit;\n $('#access').textContent=state.online?(canEdit?'EDIT · ONLINE':'READ ONLY · ONLINE'):'READ ONLY · OFFLINE';if(!state.online)notice('Showing the copy saved in this client. '+state.error);"],
  ['save',"const saved=await window.mufcDesktop.saveNotes(book);","const saved=await NotesOnline.save(book);"],
  ['saved-notice',"notice('Saved · included in the next build');","notice('Saved to server');"],
 ],
};
function apply(source){
 const file=name=>path.join(source,name);
 assert.equal(JSON.parse(fs.readFileSync(file('package.json'),'utf8')).version,'2.2.8','Base must be MUFC 2.2.8');
 for(const [name,list] of Object.entries(EDITS)){
  let text=fs.readFileSync(file(name),'utf8');for(const [label,from,to] of list)text=replaceOnce(text,from,to,name+' '+label);fs.writeFileSync(file(name),text);
 }
 fs.copyFileSync(path.join(__dirname,'notes-online.js'),file('web/notes-online.js'));
 return {changed:['package.json','web/notes.html','web/notes.js'],added:['web/notes-online.js']};
}
module.exports={apply};
