'use strict';
// Case: special events of the day. Staff write them in the app (Form > Case, sign-in only); the text of a
// record and attachments (photos, PDF) may be added. They are read in the app's Report, which is open for every employee on the
// iPhone app (employeeAppApi in desktopProtection.js).
const fs=require('node:fs'),path=require('node:path');
const {screenText}=require('./refuseReports');
const fail=(message,status=400)=>Object.assign(Error(message),{status});
const MAX_FILES=6,MAX_BYTES=10*1024*1024;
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
 db.exec(`CREATE TABLE IF NOT EXISTS case_reports(key TEXT PRIMARY KEY,date TEXT NOT NULL,case_text TEXT NOT NULL,record_text TEXT NOT NULL DEFAULT '',attachments TEXT NOT NULL DEFAULT '[]',actor TEXT NOT NULL,submitted_by TEXT NOT NULL,submitted_at TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS case_reports_date ON case_reports(date);`);
 const file=(key,index)=>path.join(folder,`${key}-${index}`);
 function put(body,user){
  const key=String(body?.id||'').toLowerCase();
  if(!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(key))throw fail('Invalid form id.');
  const caseText=screenText(body.caseText,'case'),recordText=String(body.recordText??'').trim()?screenText(body.recordText,'record'):'',files=readFiles(body.attachments),at=now();
  // The phone sends a form again after a lost answer: the same id is the same case.
  if(db.prepare('SELECT 1 FROM case_reports WHERE key=?').get(key))return {saved:true,key,repeated:true};
  const written=[];
  try{
   if(files.length)fs.mkdirSync(folder,{recursive:true,mode:0o700});
   files.forEach(({data},index)=>{written.push(file(key,index));fs.writeFileSync(file(key,index),data,{mode:0o600});});
   db.prepare('INSERT INTO case_reports(key,date,case_text,record_text,attachments,actor,submitted_by,submitted_at) VALUES(?,?,?,?,?,?,?,?)').run(key,today(at),caseText,recordText,JSON.stringify(files.map(({name,type})=>({name,type}))),String(user.uid),String(user.name||user.email||'').trim().slice(0,160),at.toISOString());
  }catch(error){for(const name of written)fs.rmSync(name,{force:true});throw error;}
  return {saved:true,key};
 }
 function query({from,to}){
  if(!validDate(from)||!validDate(to)||from>to)throw fail('Invalid date range.');
  return db.prepare('SELECT key,date,case_text AS caseText,record_text AS recordText,attachments,submitted_by AS submittedBy,submitted_at AS submittedAt FROM case_reports WHERE date>=? AND date<=? ORDER BY submitted_at DESC').all(from,to).map(row=>({...row,attachments:JSON.parse(row.attachments)}));
 }
 function attachment(key,index){
  const row=db.prepare('SELECT key,attachments FROM case_reports WHERE key=?').get(String(key)),item=row&&/^\d$/.test(index)&&JSON.parse(row.attachments)[index];
  if(!item)throw fail('Attachment not found.',404);
  try{return {type:item.type,data:fs.readFileSync(file(row.key,index))};}catch{throw fail('Attachment not found.',404);}
 }
 return {put,query,attachment};
}
function mount(app,{auth=require('./has/server/pbbAuth'),nameOf=()=>''}={}){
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
 app.get('/case-report',handler((req,res)=>{
  if(!req.desktopUser?.uid)throw fail('Employee sign-in required.',401);
  res.json({rows:local().query({from:String(req.query.from||''),to:String(req.query.to||'')})});
 }));
 // A file cannot be masked for the App Store review account.
 app.get('/case-report/attachment/:key/:index',handler((req,res)=>{
  if(!req.desktopUser?.uid)throw fail('Employee sign-in required.',401);
  if(req.reviewAccount)throw fail('Attachment not found.',404);
  const {type,data}=local().attachment(req.params.key,req.params.index);
  res.type(type).set('X-Content-Type-Options','nosniff').send(data);
 }));
}
module.exports={createStore,mount};
