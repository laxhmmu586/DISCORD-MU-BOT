'use strict';
// MUFC Desktop Notes stored on the API server (from client 2.3.0).
// Every signed-in employee on an approved desktop can read; only server owners can save.
// Routes sit under /notes..., which the desktop API guard already protects, so
// req.desktopUser is a verified employee identity, never a client-supplied email.
const fs=require('node:fs/promises'),path=require('node:path'),crypto=require('node:crypto');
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
  return {id:id(s.id),title:text(s.title,200),...(s.private===true?{private:true}:{}),...(s.groups===undefined?{}:{groups:validateGroups(s.groups)}),pages:s.pages.map(n=>({id:id(n?.id),title:text(n.title,200),body:text(n.body,200000),marks:validateMarks(n.marks,n.body)}))};
 })};
}

// Broadcast: a page named 【GROUP】Name is in the category GROUP. `groups` of a section is the order of
// its categories, with the empty ones; categories that only page names have follow after it.
const groupName=v=>typeof v==='string'?v.replace(/[【】]/g,'').trim().toUpperCase():'';
function splitTitle(title){const m=/^【([^】]*)】\s*(.*\S)\s*$/s.exec(title);return m&&groupName(m[1])?{group:groupName(m[1]),name:m[2]}:{group:'',name:title};}
const groupsOf=s=>[...new Set([...(s.groups||[]),...s.pages.map(p=>splitTitle(p.title).group)])].filter(Boolean);
function validateGroups(groups){
 if(!Array.isArray(groups)||groups.length>50)throw Error('Too many categories.');
 if(groups.some(g=>typeof g!=='string'||!g||g.length>60||g!==groupName(g))||new Set(groups).size!==groups.length)throw Error('Invalid category.');
 return [...groups];
}

// A private section is only for the server owners: nobody else gets its pages, pictures or name.
const visibleTo=(notebook,owner)=>notebook&&(owner?notebook:{...notebook,sections:notebook.sections.filter(s=>!s.private)});

// ---- The iPhone app: pages without their pictures, and one change at a time ----
// The whole notebook with its base64 pictures is too much for a phone to load and send back
// on every edit. The app reads GET /notes-book?view=app, loads pictures one by one, and posts
// { change } instead of { baseRevision, notebook }.
const pageTag=page=>crypto.createHash('sha256').update(JSON.stringify([page.title,page.body,page.marks||[]])).digest('hex').slice(0,16);
function appView(notebook){
 return notebook&&{version:1,updatedAt:notebook.updatedAt,sections:notebook.sections.map(s=>({id:s.id,title:s.title,...(s.private?{private:true}:{}),...(s.groups?{groups:s.groups}:{}),pages:s.pages.map(p=>({
  id:p.id,title:p.title,body:p.body,tag:pageTag(p),marks:(p.marks||[]).map(m=>m.type==='image'?{id:m.id,start:m.start,end:m.end,type:m.type}:m)}))}))};
}
function findImage(notebook,id){
 for(const s of notebook?.sections||[])for(const p of s.pages)for(const m of p.marks||[])if(m.type==='image'&&m.id===id){
  const [,type,data]=/^data:(image\/(?:png|jpeg));base64,(.*)$/s.exec(m.value)||[];
  return type?{type,data:Buffer.from(data,'base64')}:null;
 }
 return null;
}
const refuse=(status,message)=>Object.assign(Error(message),{status});
// Returns a changed copy. `tag` is the page's tag when the app loaded it: an edit of a page
// that someone else changed or deleted since then is refused, other changes do not matter.
function applyChange(notebook,change){
 const book=structuredClone(notebook||{version:1,updatedAt:'',sections:[]});
 const section=()=>{const s=book.sections.find(x=>x.id===change.sectionId);if(!s)throw refuse(409,'This section was deleted elsewhere. Refresh Notes.');return s;};
 const at=s=>{const i=s.pages.findIndex(x=>x.id===change.pageId);
  if(i<0||pageTag(s.pages[i])!==change.tag)throw refuse(409,'This page was changed elsewhere. Copy your text, then refresh Notes.');return i;};
 const title=v=>{const t=typeof v==='string'?v.trim():'';if(!t)throw refuse(400,'Enter a name.');return t;};
 const group=v=>{const g=groupName(v);if(!g)throw refuse(400,'Enter a name.');return g;};
 const regroup=(s,from,to)=>{for(const p of s.pages){const t=splitTitle(p.title);if(t.group===from)p.title=to?`【${to}】${t.name}`:t.name;}};
 switch(change?.type){
  case 'addSection':book.sections.push({id:change.sectionId,title:title(change.title),pages:[]});break;
  case 'renameSection':section().title=title(change.title);break;
  case 'setPrivate':{const s=section();if(change.private===true)s.private=true;else delete s.private;break;}
  // `pages`: how many pages the person was told would go too.
  case 'deleteSection':{const s=section();if(s.pages.length!==(Number(change.pages)||0))throw refuse(409,change.pages===undefined?'Delete the pages of this section first.':'This section was changed elsewhere. Refresh Notes.');book.sections.splice(book.sections.indexOf(s),1);break;}
  // Sections that were added elsewhere meanwhile stay at the end.
  case 'orderSections':{
   const ids=Array.isArray(change.sectionIds)?change.sectionIds:[],place=s=>{const i=ids.indexOf(s.id);return i<0?ids.length:i;};
   book.sections.sort((a,b)=>place(a)-place(b));break;
  }
  case 'addGroup':{const s=section(),g=group(change.title),all=groupsOf(s);if(all.includes(g))throw refuse(400,'This category already exists.');s.groups=[...all,g];break;}
  case 'renameGroup':{
   const s=section(),from=group(change.group),to=group(change.title),all=groupsOf(s);
   if(!all.includes(from))throw refuse(409,'This category was deleted elsewhere. Refresh the page.');
   if(to!==from&&all.includes(to))throw refuse(400,'This category already exists.');
   s.groups=all.map(g=>g===from?to:g);regroup(s,from,to);break;
  }
  // The pages stay, without a category.
  case 'deleteGroup':{const s=section(),g=group(change.group);s.groups=groupsOf(s).filter(x=>x!==g);regroup(s,g,'');break;}
  case 'orderGroups':{
   const s=section(),ids=Array.isArray(change.groups)?change.groups:[],place=g=>{const i=ids.indexOf(g);return i<0?ids.length:i;};
   s.groups=groupsOf(s).sort((a,b)=>place(a)-place(b));break;
  }
  case 'addPage':section().pages.push({id:change.pageId,title:title(change.title),body:change.body,marks:change.marks||[]});break;
  case 'savePage':{
   const s=section(),i=at(s),old=new Map((s.pages[i].marks||[]).map(m=>[m.id,m]));
   // Pictures the page already had come back without their data.
   const marks=(change.marks||[]).map(m=>m?.type==='image'&&m.value===undefined?{...m,value:old.get(m.id)?.value}:m);
   s.pages[i]={id:change.pageId,title:title(change.title),body:change.body,marks};break;
  }
  case 'deletePage':{const s=section();s.pages.splice(at(s),1);break;}
  default:throw refuse(400,'Unknown change.');
 }
 return book;
}

function createNotesBook({file=process.env.MUFC_NOTES_FILE||path.join(__dirname,'data','notes-book.json'),now=()=>new Date(),empty=null}={}){
 let queue=Promise.resolve();
 async function read(){
  try{const stored=JSON.parse(await fs.readFile(file,'utf8'));return {revision:Number(stored.revision)||0,updatedAt:stored.updatedAt||'',updatedBy:stored.updatedBy||'',notebook:stored.notebook?validateNotebook(stored.notebook):null};}
  catch(error){if(error.code==='ENOENT')return {revision:0,updatedAt:'',updatedBy:'',notebook:structuredClone(empty)};throw error;}
 }
 // Saves run one at a time; a save based on an older revision is refused so two
 // open editors never silently overwrite each other.
 function save(notebook,baseRevision,email){
  return write(email,current=>{
   if(Number(baseRevision)!==current.revision)throw refuse(409,'Notes were changed elsewhere. Reload Notes before saving.');
   // MUFC Desktop does not know private sections: its save must never open one.
   const closed=new Set((current.notebook?.sections||[]).filter(s=>s.private).map(s=>s.id));
   return Array.isArray(notebook?.sections)?{...notebook,sections:notebook.sections.map(s=>closed.has(s?.id)?{...s,private:true}:s)}:notebook;
  });
 }
 const change=(edit,email)=>write(email,async current=>{
  const next=applyChange(current.notebook,edit);
  // A deleted section that had pages is kept in a file of its own beside the book, for a restore by hand.
  const gone=edit.type==='deleteSection'?current.notebook.sections.find(s=>s.id===edit.sectionId):null;
  if(gone&&gone.pages.length)await fs.writeFile(`${file}.deleted-${now().toISOString().replace(/[:.]/g,'-')}.json`,JSON.stringify({deletedBy:email,section:gone})+'\n');
  return next;
 });
 function write(email,next){
  const run=queue.then(async()=>{
   const current=await read();
   const clean=validateNotebook(await next(current)),at=now().toISOString();clean.updatedAt=at;
   const stored={revision:current.revision+1,updatedAt:at,updatedBy:email,notebook:clean};
   await fs.mkdir(path.dirname(file),{recursive:true});
   await fs.copyFile(file,file+'.bak').catch(error=>{if(error.code!=='ENOENT')throw error;});
   await fs.writeFile(file+'.tmp',JSON.stringify(stored)+'\n');await fs.rename(file+'.tmp',file);
   return stored;
  });
  queue=run.catch(()=>{});return run;
 }
 return {read,save,change};
}

// `path` is where the book is served; it must begin with /notes, which the desktop API guard protects.
function mountNotesBook(app,{path:base='/notes-book',...options}={}){
 const book=createNotesBook(options);
 const email=req=>String(req.desktopUser?.email||'').trim().toLowerCase();
 const owner=req=>Boolean(req.desktopUser)&&isOwner(email(req));
 app.get(base,async(req,res)=>{
  try{const state=await book.read();res.set('Cache-Control','private, no-store');state.notebook=visibleTo(state.notebook,owner(req));if(req.query?.view==='app')state.notebook=appView(state.notebook);return res.json({...state,canEdit:owner(req)});}
  catch(error){return res.status(500).json({error:error.message||'Notes lookup failed.'});}
 });
 app.get(base+'/image/:id',async(req,res)=>{
  try{
   const image=findImage(visibleTo((await book.read()).notebook,owner(req)),req.params.id);
   if(!image)return res.status(404).json({error:'This picture is no longer in Notes.'});
   return res.set('Cache-Control','private, no-store').type(image.type).send(image.data);
  }catch(error){return res.status(500).json({error:error.message||'Notes lookup failed.'});}
 });
 app.post(base,async(req,res)=>{
  if(!owner(req))return res.status(403).json({error:'Notes are read-only for this account.'});
  try{
   if(req.body?.change){const stored=await book.change(req.body.change,email(req));return res.json({...stored,notebook:appView(stored.notebook),canEdit:true});}
   const stored=await book.save(req.body?.notebook,req.body?.baseRevision,email(req));return res.json(stored);}
  catch(error){return res.status(error.status||400).json({error:error.message||'Notes save failed.'});}
 });
 return book;
}
// The announcements of the app's Broadcast page: a book of its own with two fixed sections.
const EMPTY_BROADCAST={version:1,updatedAt:'',sections:[{id:'departure',title:'Departure',pages:[]},{id:'arrival',title:'Arrival',pages:[]}]};
const mountBroadcastBook=(app,options={})=>mountNotesBook(app,{path:'/notes-broadcast',file:process.env.MUFC_BROADCAST_FILE||path.join(__dirname,'data','broadcast-book.json'),empty:EMPTY_BROADCAST,...options});
module.exports={mountBroadcastBook,createNotesBook,mountNotesBook,validateNotebook,appView,pageTag};
