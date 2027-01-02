'use strict';
// Case: special events of the day. Staff write them in the app (Form > Case, sign-in only); the text of a
// record and attachments (photos, PDF) may be added. They are read in the app's Report, which is open for every employee on the
// iPhone app (employeeAppApi in desktopProtection.js).
const fs=require('node:fs'),path=require('node:path');
const {screenText}=require('./refuseReports');
const fail=(message,status=400)=>Object.assign(Error(message),{status});
const MAX_FILES=6,MAX_BYTES=10*1024*1024,MAX_COMMENT=1000;
const UUID=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const validDate=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&!Number.isNaN(Date.parse(d+'T12:00:00Z'))&&new Date(d+'T12:00:00Z').toISOString().slice(0,10)===d;
// The day in Los Angeles, whatever the phone's clock says.
const today=now=>new Intl.DateTimeFormat('en-CA',{timeZone:'America/Los_Angeles',year:'numeric',month:'2-digit',day:'2-digit'}).format(now);
// What the file is, by its first bytes, not by its name.
function fileType(data){
 if(data[0]===0xff&&data[1]===0xd8)return 'image/jpeg';
 if(data.subarray(0,4).equals(Buffer.from([0x89,0x50,0x4e,0x47])))return 'image/png';
 if(data.subarray(0,5).toString('latin1')==='%PDF-')return 'application/pdf';
 return '';
}
function readFiles(input){
 if(input===undefined||input===null)return [];
 if(!Array.isArray(input)||input.length>MAX_FILES)throw fail(`Use no more than ${MAX_FILES} attachments.`);
 return input.map(item=>{
  const data=Buffer.from(String(item?.contentBase64||''),'base64'),type=fileType(data);
  if(!data.length||data.length>MAX_BYTES||!type)throw fail('Attachments must be photos or PDF files, 10 MB each at most.');
  return {data,type,name:String(item.name||'').replace(/[\u0000-\u001f\u007f/\\]+/g,' ').trim().slice(0,120)||(type==='application/pdf'?'Document.pdf':'Photo')};
 });
}
function createStore(db,folder,now=()=>new Date()){
 db.exec(`CREATE TABLE IF NOT EXISTS case_reports(key TEXT PRIMARY KEY,date TEXT NOT NULL,case_text TEXT NOT NULL,record_text TEXT NOT NULL DEFAULT '',attachments TEXT NOT NULL DEFAULT '[]',actor TEXT NOT NULL,email TEXT NOT NULL,submitted_by TEXT NOT NULL,submitted_at TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS case_reports_date ON case_reports(date);
 CREATE TABLE IF NOT EXISTS case_comments(id TEXT PRIMARY KEY,case_key TEXT NOT NULL,actor TEXT NOT NULL,email TEXT NOT NULL,name TEXT NOT NULL,comment TEXT NOT NULL,photo INTEGER NOT NULL DEFAULT 0,at TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS case_comments_case ON case_comments(case_key);`);
 const file=(key,index)=>path.join(folder,`${key}-${index}`);
 function put(body,user){
  const key=String(body?.id||'').toLowerCase();
  if(!UUID.test(key))throw fail('Invalid form id.');
  const caseText=screenText(body.caseText,'case'),recordText=String(body.recordText??'').trim()?screenText(body.recordText,'record'):'',files=readFiles(body.attachments),at=now();
  // The phone sends a form again after a lost answer: the same id is the same case.
  if(db.prepare('SELECT 1 FROM case_reports WHERE key=?').get(key))return {saved:true,key,repeated:true};
  const written=[];
  try{
   if(files.length)fs.mkdirSync(folder,{recursive:true,mode:0o700});
   files.forEach(({data},index)=>{written.push(file(key,index));fs.writeFileSync(file(key,index),data,{mode:0o600});});
   db.prepare('INSERT INTO case_reports(key,date,case_text,record_text,attachments,actor,email,submitted_by,submitted_at) VALUES(?,?,?,?,?,?,?,?,?)').run(key,today(at),caseText,recordText,JSON.stringify(files.map(({name,type})=>({name,type}))),String(user.uid),String(user.email||''),String(user.name||user.email||'').trim().slice(0,160),at.toISOString());
  }catch(error){for(const name of written)fs.rmSync(name,{force:true});throw error;}
  return {saved:true,key};
 }
 function query({from,to}){
  if(!validDate(from)||!validDate(to)||from>to)throw fail('Invalid date range.');
  const rows=db.prepare('SELECT key,date,case_text AS caseText,record_text AS recordText,attachments,actor AS who,email,submitted_by AS submittedBy,submitted_at AS submittedAt,(SELECT COUNT(*) FROM case_comments WHERE case_key=case_reports.key) AS commentCount FROM case_reports WHERE date>=? AND date<=? ORDER BY submitted_at DESC').all(from,to);
  return {rows:rows.map(({email,...row})=>({...row,attachments:JSON.parse(row.attachments)})),writers:[...new Map(rows.map(({who,email,submittedBy})=>[who,{email,name:submittedBy}]))]};
 }
 function attachment(key,index){
  const row=db.prepare('SELECT key,attachments FROM case_reports WHERE key=?').get(String(key)),item=row&&/^\d$/.test(index)&&JSON.parse(row.attachments)[index];
  if(!item)throw fail('Attachment not found.',404);
  try{return {type:item.type,data:fs.readFileSync(file(row.key,index))};}catch{throw fail('Attachment not found.',404);}
 }
 // Comments on a case, by everyone: a text, or a photo. The same id sent again is the same comment.
 const photoFile=id=>path.join(folder,'comment-'+id);
 const view=uid=>row=>({id:row.id,who:row.actor,mine:row.actor===uid,comment:row.comment,photo:Boolean(row.photo),at:row.at});
 function addComment(body,user){
  const id=String(body?.id||'').toLowerCase(),key=String(body?.caseKey||'');
  if(!UUID.test(id))throw fail('Invalid comment id.');
  if(!db.prepare('SELECT 1 FROM case_reports WHERE key=?').get(key))throw fail('Case not found.',404);
  const get=db.prepare('SELECT * FROM case_comments WHERE id=?'),old=get.get(id);
  if(old){if(old.actor!==String(user.uid)||old.case_key!==key)throw fail('Invalid comment id.');return view(old.actor)(old);}
  let comment='',photo=null;
  if(body.photoBase64){
   photo=Buffer.from(String(body.photoBase64),'base64');
   if(photo.length>MAX_BYTES||!fileType(photo).startsWith('image/'))throw fail('The photo must be a JPEG or PNG, 10 MB at most.');
  }else{
   comment=screenText(body.comment,'comment').trim();
   if(comment.length>MAX_COMMENT)throw fail(`A comment has up to ${MAX_COMMENT} characters.`);
  }
  try{
   if(photo){fs.mkdirSync(folder,{recursive:true,mode:0o700});fs.writeFileSync(photoFile(id),photo,{mode:0o600});}
   db.prepare('INSERT INTO case_comments VALUES(?,?,?,?,?,?,?,?)').run(id,key,String(user.uid),String(user.email||''),String(user.name||user.email||'').trim().slice(0,160),comment,photo?1:0,now().toISOString());
  }catch(error){if(photo)fs.rmSync(photoFile(id),{force:true});throw error;}
  return view(String(user.uid))(get.get(id));
 }
 function comments(key,uid){
  if(!db.prepare('SELECT 1 FROM case_reports WHERE key=?').get(String(key)))throw fail('Case not found.',404);
  const rows=db.prepare('SELECT * FROM case_comments WHERE case_key=? ORDER BY rowid').all(String(key));
  return {comments:rows.map(view(String(uid))),writers:[...new Map(rows.map(({actor,email,name})=>[actor,{email,name}]))]};
 }
 // One's own only.
 function deleteComment(id,user){
  const row=db.prepare('SELECT * FROM case_comments WHERE id=?').get(String(id||''));
  if(!row)throw fail('Comment not found or already deleted.',404);
  if(row.actor!==String(user.uid))throw fail('You can only delete your own comments.',403);
  db.prepare('DELETE FROM case_comments WHERE id=?').run(row.id);
  if(row.photo)fs.rmSync(photoFile(row.id),{force:true});
  return {deleted:true};
 }
 function commentPhoto(id){
  const row=db.prepare('SELECT id FROM case_comments WHERE id=? AND photo=1').get(String(id));
  if(!row)throw fail('Photo not found.',404);
  try{const data=fs.readFileSync(photoFile(row.id));return {type:fileType(data),data};}catch{throw fail('Photo not found.',404);}
 }
 return {put,query,attachment,addComment,comments,deleteComment,commentPhoto};
}
function mount(app,{auth=require('./has/server/pbbAuth'),nameOf=()=>'',peopleOf=()=>({avatars:{},names:{}})}={}){
 let store;
 const local=()=>{
  if(store)return store;
  const db=require('./reportSqlite').local().db;
  return store=createStore(db,process.env.CASE_FILES_DIR||path.join(path.dirname(db.name),'case-files'));
 };
 const handler=fn=>async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{await fn(req,res);}catch(error){
   if(!error.status)console.error('Case report error:',error.message);
   res.status(error.status||500).json({error:error.status?error.message:'The case could not be saved or read. Please try again.'});
  }
 };
 app.post('/case-submissions',handler(async(req,res)=>{
  const user=await auth.authenticate(req).catch(()=>null);
  if(!user?.uid)throw fail('Employee sign-in required.',401);
  if(!auth.isEmployee(user))throw fail('Only employees can use this form.',403);
  res.status(201).json(local().put(req.body,{...user,name:nameOf(user)}));
 }));
 // Name (the nickname, if there is one) and photo of who wrote; `known` are those whose photo the phone has.
 const peopleIn=(writers,known=new Set())=>{
  let found={avatars:{},names:{}};
  try{found=peopleOf([...new Set(writers.map(([,person])=>person.email).filter(Boolean))]);}catch(error){console.error('Case people:',error.message);}
  return writers.map(([who,{email,name}])=>({who,name:found.names[email]||name,...(!known.has(who)&&found.avatars[email]?{avatar:found.avatars[email]}:{})}));
 };
 app.get('/case-report',handler((req,res)=>{
  if(!req.desktopUser?.uid)throw fail('Employee sign-in required.',401);
  const {rows,writers}=local().query({from:String(req.query.from||''),to:String(req.query.to||'')});
  res.json({rows,people:peopleIn(writers)});
 }));
 // A file cannot be masked for the App Store review account.
 app.get('/case-report/attachment/:key/:index',handler((req,res)=>{
  if(!req.desktopUser?.uid)throw fail('Employee sign-in required.',401);
  if(req.reviewAccount)throw fail('Attachment not found.',404);
  const {type,data}=local().attachment(req.params.key,req.params.index);
  res.type(type).set('X-Content-Type-Options','nosniff').send(data);
 }));
 // Comments, as in LBS. Everyone who may read the cases writes.
 const reader=req=>{if(!req.desktopUser?.uid)throw fail('Employee sign-in required.',401);return req.desktopUser;};
 const writer=req=>{const user=reader(req);if(!auth.isEmployee(user))throw fail('Only employees can comment.',403);return {...user,name:nameOf(user)};};
 app.get('/case-report/comments/:key',handler((req,res)=>{
  const {comments,writers}=local().comments(req.params.key,reader(req).uid);
  res.json({comments,people:peopleIn(writers,new Set(String(req.query.known||'').split(',')))});
 }));
 app.post('/case-report/comments',handler((req,res)=>{res.status(201).json({comment:local().addComment(req.body,writer(req))});}));
 app.post('/case-report/comments/delete',handler((req,res)=>{res.json(local().deleteComment(req.body?.id,writer(req)));}));
 app.get('/case-report/comment-photo/:id',handler((req,res)=>{
  reader(req);if(req.reviewAccount)throw fail('Photo not found.',404);
  const {type,data}=local().commentPhoto(req.params.id);
  res.type(type).set('X-Content-Type-Options','nosniff').send(data);
 }));
}
module.exports={createStore,mount};
