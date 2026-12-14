'use strict';
// MUFC Desktop Notes stored on the API server (from client 2.3.0).
// Every signed-in employee on an approved desktop can read; only server owners can save.
// Routes sit under /notes..., which the desktop API guard already protects, so
// req.desktopUser is a verified employee identity, never a client-supplied email.
const fs=require('node:fs/promises'),path=require('node:path');
const {validate:validateMarks}=require('./notesFormat');
const {isOwner}=require('./has/server/serverOwners');

// LAKE 2026-12-13: Notes may hold up to 500 MB (images are base64 text in the JSON).
const MAX_IMAGE_CHARS=480*1024*1024;
function validateNotebook(data){
 if(data?.version!==1||!Array.isArray(data.sections)||data.sections.length>100)throw Error('Invalid notebook.');
 let imageChars=0;
 for(const section of data.sections)for(const page of section?.pages||[])for(const mark of page?.marks||[])
  if(mark?.type==='image'){imageChars+=typeof mark.value==='string'?mark.value.length:0;if(imageChars>MAX_IMAGE_CHARS)throw Error('Notebook exceeds 500 MB. Reduce image sizes before saving.');}
 const ids=new Set();
 const id=v=>{if(typeof v!=='string'||!v||v.length>100||ids.has(v))throw Error('Invalid or duplicate ID.');ids.add(v);return v;};
 const text=(v,max)=>{if(typeof v!=='string'||v.length>max)throw Error('Invalid note text.');return v;};
 return {version:1,updatedAt:typeof data.updatedAt==='string'?data.updatedAt:'',sections:data.sections.map(s=>{
  if(!Array.isArray(s?.pages)||s.pages.length>500)throw Error('Too many pages.');
  return {id:id(s.id),title:text(s.title,200),pages:s.pages.map(n=>({id:id(n?.id),title:text(n.title,200),body:text(n.body,200000),marks:validateMarks(n.marks,n.body)}))};
 })};
}

function createNotesBook({file=process.env.MUFC_NOTES_FILE||path.join(__dirname,'data','notes-book.json'),now=()=>new Date()}={}){
 let queue=Promise.resolve();
 async function read(){
  try{const stored=JSON.parse(await fs.readFile(file,'utf8'));return {revision:Number(stored.revision)||0,updatedAt:stored.updatedAt||'',updatedBy:stored.updatedBy||'',notebook:stored.notebook?validateNotebook(stored.notebook):null};}
  catch(error){if(error.code==='ENOENT')return {revision:0,updatedAt:'',updatedBy:'',notebook:null};throw error;}
 }
 // Saves run one at a time; a save based on an older revision is refused so two
 // open editors never silently overwrite each other.
 function save(notebook,baseRevision,email){
  const run=queue.then(async()=>{
   const current=await read();
   if(Number(baseRevision)!==current.revision){const error=Error('Notes were changed elsewhere. Reload Notes before saving.');error.status=409;throw error;}
   const clean=validateNotebook(notebook),at=now().toISOString();clean.updatedAt=at;
   const stored={revision:current.revision+1,updatedAt:at,updatedBy:email,notebook:clean};
   await fs.mkdir(path.dirname(file),{recursive:true});
   await fs.copyFile(file,file+'.bak').catch(error=>{if(error.code!=='ENOENT')throw error;});
   await fs.writeFile(file+'.tmp',JSON.stringify(stored)+'\n');await fs.rename(file+'.tmp',file);
   return stored;
  });
  queue=run.catch(()=>{});return run;
 }
 return {read,save};
}

function mountNotesBook(app,options={}){
 const book=createNotesBook(options);
 const email=req=>String(req.desktopUser?.email||'').trim().toLowerCase();
 app.get('/notes-book',async(req,res)=>{
  try{const state=await book.read();res.set('Cache-Control','private, no-store');return res.json({...state,canEdit:Boolean(req.desktopUser)&&isOwner(email(req))});}
  catch(error){return res.status(500).json({error:error.message||'Notes lookup failed.'});}
 });
 app.post('/notes-book',async(req,res)=>{
  if(!req.desktopUser||!isOwner(email(req)))return res.status(403).json({error:'Notes are read-only for this account.'});
  try{const stored=await book.save(req.body?.notebook,req.body?.baseRevision,email(req));return res.json(stored);}
  catch(error){return res.status(error.status||400).json({error:error.message||'Notes save failed.'});}
 });
 return book;
}
module.exports={createNotesBook,mountNotesBook,validateNotebook};
