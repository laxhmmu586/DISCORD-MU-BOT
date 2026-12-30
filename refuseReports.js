'use strict';
// Refuse: passengers we did not let board. Staff fill in the form in the app (sign-in only);
// the records hold passport details, so reading them needs an approved device (desktopProtection.js).
const fs=require('node:fs'),path=require('node:path');
const MAX_PHOTOS=6,MAX_RECORD_PHOTOS=10,MAX_BYTES=20*1024*1024,MAX_TEXT=8000;
const fail=(message,status=400)=>Object.assign(Error(message),{status});
// The station manager is told of every form, reads it without an approved device, and may acknowledge it.
const isStationManager=(user,auth=require('./has/server/pbbAuth'))=>auth.isEmployee(user)&&String(user.email||'').trim().toLowerCase()===(process.env.STATION_MANAGER_EMAIL||'kk@mu.com').trim().toLowerCase();
const text=(value,max)=>String(value??'').replace(/[\u0000-\u001f\u007f]+/g,' ').trim().slice(0,max);
// Card numbers in a ticket text: only the first and last four digits are kept. The phone hides them
// too (ScreenText.hideCards), this is for what was typed or changed there. A ticket number has 13 digits and stays.
const luhn=digits=>[...digits].reverse().reduce((sum,d,i)=>sum+(i%2?(d*2>9?d*2-9:d*2):+d),0)%10===0;
function hideRun(run){
 const at=[...run].map((c,i)=>/[0-9A-Z]/i.test(c)?i:-1).filter(i=>i>=0),hidden=new Set(at.slice(4,-4));
 return [...run].map((c,i)=>hidden.has(i)?'X':c).join('');
}
function hideCards(value){
 const card=run=>{const digits=run.replace(/\D/g,'');return /^[2-6]/.test(digits)&&luhn(digits);};
 return value
  // In one piece; a few digits may have been read as letters.
  .replace(/(?<!\d)\d[\dOQDILBSZG]{13,18}(?!\d)/gi,run=>run.replace(/\D/g,'').length<12||/^\d{13}(?!\d)/.test(run)?run:hideRun(run))
  // In groups, then broken over two lines (the next line may start with the frame of the FOP box).
  .replace(/(?<!\d)\d(?:[ -]?\d){13,18}(?!\d)/g,run=>/^[2-6]\d{3}([ -]\d{4}){3}/.test(run)||card(run)?hideRun(run):run)
  .replace(/(?<!\d)\d(?:(?:[ -]|\n[ |/]*)?\d){13,18}(?!\d)/g,run=>card(run)?hideRun(run):run);
}
// The text of an Eterm screen: its lines and columns are kept.
function screenText(value,label){
 const lines=String(value??'').replace(/\r\n?/g,'\n').replace(/\t/g,' ').replace(/[\u0000-\u0009\u000b-\u001f\u007f]/g,'').split('\n').map(line=>line.trimEnd());
 while(lines.length&&!lines[0])lines.shift();
 while(lines.length&&!lines[lines.length-1])lines.pop();
 const out=lines.join('\n');
 if(!out)throw fail(`The ${label} text is required.`);
 if(out.length>MAX_TEXT)throw fail(`The ${label} text is too long.`);
 return hideCards(out);
}
const validDate=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&!Number.isNaN(Date.parse(d+'T12:00:00Z'))&&new Date(d+'T12:00:00Z').toISOString().slice(0,10)===d;
function photoType(data){
 if(data[0]===0xff&&data[1]===0xd8)return 'image/jpeg';
 if(data.subarray(0,4).equals(Buffer.from([0x89,0x50,0x4e,0x47])))return 'image/png';
 return '';
}
function normalize(body){
 const row={key:String(body.id||'').toLowerCase(),date:String(body.date||''),flightNo:text(body.flightNo,10).toUpperCase().replace(/\s/g,''),passenger:text(body.passenger,160).toUpperCase(),
  reason:text(body.reason,500),ticketNumber:text(body.ticketNumber,40).replace(/[\s-]/g,''),
  passportNumber:text(body.passportNumber,20).toUpperCase().replace(/\s/g,''),nationality:text(body.nationality,3).toUpperCase(),birthDate:String(body.birthDate||''),passportExpiry:String(body.passportExpiry||''),remark:text(body.remark,1000)};
 if(!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(row.key))throw fail('Invalid form id.');
 if(!validDate(row.date))throw fail('A valid flight date is required.');
 if(!/^MU\d{3,4}$/.test(row.flightNo))throw fail('Invalid flight number.');
 row.recordText=screenText(body.recordText,'record');row.ticketText=screenText(body.ticketText,'ticket');
 if(!row.passenger||!row.reason)throw fail('Passenger name and reason are required.');
 if(row.ticketNumber&&!/^\d{13}$/.test(row.ticketNumber))throw fail('A ticket number has 13 digits.');
 for(const day of [row.birthDate,row.passportExpiry])if(day&&!validDate(day))throw fail('Invalid passport date.');
 return row;
}
function readPhotos(input){
 if(input===undefined||input===null)return [];
 if(!Array.isArray(input)||input.length>MAX_PHOTOS)throw fail(`Use no more than ${MAX_PHOTOS} photos.`);
 return input.map(item=>{const data=Buffer.from(String(item?.contentBase64||''),'base64');if(!data.length||data.length>MAX_BYTES||!photoType(data))throw fail('Photos must be JPEG or PNG, 20 MB each at most.');return data;});
}
function createStore(db,folder){
 db.exec(`CREATE TABLE IF NOT EXISTS refuse_reports(key TEXT PRIMARY KEY,date TEXT NOT NULL,flight TEXT NOT NULL,data TEXT NOT NULL,remark TEXT NOT NULL DEFAULT '',photos INTEGER NOT NULL DEFAULT 0,actor TEXT NOT NULL,submitted_by TEXT NOT NULL,submitted_at TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS refuse_reports_date ON refuse_reports(date,flight);
 CREATE TABLE IF NOT EXISTS refuse_changes(id INTEGER PRIMARY KEY,record_key TEXT NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL,before_remark TEXT NOT NULL,after_remark TEXT NOT NULL);`);
 const columns=db.prepare('PRAGMA table_info(refuse_reports)').all().map(column=>column.name);
 for(const column of ['acknowledged_by','acknowledged_at','manager_comment'])if(!columns.includes(column))db.exec(`ALTER TABLE refuse_reports ADD COLUMN ${column} TEXT NOT NULL DEFAULT ''`);
 const get=db.prepare('SELECT * FROM refuse_reports WHERE key=?');
 const view=r=>({key:r.key,date:r.date,flightNo:r.flight,...JSON.parse(r.data),remark:r.remark,photos:r.photos,submittedBy:r.submitted_by,submittedAt:r.submitted_at,acknowledgedBy:r.acknowledged_by,acknowledgedAt:r.acknowledged_at,managerComment:r.manager_comment});
 const file=(key,index)=>path.join(folder,`${key}-${index}`);
 const save=(key,from,photos)=>{
  const written=[];
  try{
   if(photos.length)fs.mkdirSync(folder,{recursive:true,mode:0o700});
   photos.forEach((data,index)=>{const name=file(key,from+index);written.push(name);fs.writeFileSync(name,data,{mode:0o600});});
  }catch(error){discard(written);throw error;}
  return written;
 };
 const discard=names=>{for(const name of names)fs.rmSync(name,{force:true});};
 function put(body,user){
  const row=normalize(body||{}),photos=readPhotos(body.photos);
  // The phone sends a form again after a lost answer: the same id is the same record.
  if(get.get(row.key))return {saved:true,key:row.key,repeated:true};
  const written=save(row.key,0,photos);
  try{
   const {key,date,flightNo,remark,...data}=row;
   db.prepare('INSERT INTO refuse_reports(key,date,flight,data,remark,photos,actor,submitted_by,submitted_at) VALUES(?,?,?,?,?,?,?,?,?)').run(key,date,flightNo,JSON.stringify(data),remark,photos.length,String(user.uid),text(user.name||user.email,160),new Date().toISOString());
  }catch(error){discard(written);throw error;}
  return {saved:true,key:row.key};
 }
 function query({from='',to='',flight=''}={}){
  if(from&&!validDate(from)||to&&!validDate(to)||from&&to&&from>to)throw fail('Invalid date range.');
  return db.prepare("SELECT * FROM refuse_reports WHERE (?='' OR date>=?) AND (?='' OR date<=?) AND (?='' OR flight=?) ORDER BY date DESC,submitted_at DESC").all(from,from,to,to,flight,flight)
   .map(view);
 }
 function read(key){const row=get.get(String(key||'').toLowerCase());if(!row)throw fail('Record not found.',404);return view(row);}
 // Only the first time counts. The comment is optional.
 function acknowledge(key,user,comment=''){
  if(typeof comment!=='string'||comment.length>1000)throw fail('A comment has up to 1000 characters.');
  const {key:id}=read(key);
  db.prepare("UPDATE refuse_reports SET acknowledged_by=?,acknowledged_at=?,manager_comment=? WHERE key=? AND acknowledged_at=''").run(text(user.name||user.email,160),new Date().toISOString(),comment.replace(/\r\n?/g,'\n').replace(/[\u0000-\u0009\u000b-\u001f\u007f]/g,' ').trim(),id);
  return read(id);
 }
 function remark(key,value,actor){
  if(typeof value!=='string'||value.length>1000)throw fail('Invalid remark.');
  return db.transaction(()=>{
   const row=get.get(String(key||''));if(!row)throw fail('Record not found.',404);
   if(row.remark!==value){
    db.prepare('UPDATE refuse_reports SET remark=? WHERE key=?').run(value,row.key);
    db.prepare('INSERT INTO refuse_changes(record_key,actor,at,before_remark,after_remark) VALUES(?,?,?,?,?)').run(row.key,String(actor),new Date().toISOString(),row.remark,value);
   }
   return {saved:true,remark:value};
  })();
 }
 // Photos added to a saved record, after the ones it has.
 function addPhotos(key,input){
  const row=get.get(String(key||''));if(!row)throw fail('Record not found.',404);
  const photos=readPhotos(input);if(!photos.length)throw fail('Choose a photo.');
  if(row.photos+photos.length>MAX_RECORD_PHOTOS)throw fail(`A record holds up to ${MAX_RECORD_PHOTOS} photos.`);
  const written=save(row.key,row.photos,photos);
  try{db.prepare('UPDATE refuse_reports SET photos=? WHERE key=?').run(row.photos+photos.length,row.key);}catch(error){discard(written);throw error;}
  return {saved:true,photos:row.photos+photos.length};
 }
 function photo(key,index){
  const row=get.get(String(key||'')),n=Number(index);
  if(!row||!/^\d$/.test(String(index))||n>=row.photos)throw fail('Photo not found.',404);
  try{return fs.readFileSync(file(row.key,n));}catch{throw fail('Photo not found.',404);}
 }
 return {put,query,read,acknowledge,remark,addPhotos,photo};
}
const sendPhoto=(res,data)=>res.type(photoType(data)).set('X-Content-Type-Options','nosniff').send(data);
function mount(app,{auth=require('./has/server/pbbAuth'),nameOf=()=>'',push}={}){
 let store;
 const local=()=>{
  if(store)return store;
  const db=require('./reportSqlite').local().db;
  return store=createStore(db,process.env.REFUSE_PHOTOS_DIR||path.join(path.dirname(db.name),'refuse-photos'));
 };
 const handler=(fn,signIn)=>async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{
   const user=signIn?await auth.authenticate(req).catch(()=>null):req.desktopUser;
   if(!user?.uid)throw fail('Employee sign-in required.',401);
   if(signIn&&!auth.isEmployee(user))throw fail('Only employees can use this form.',403);
   await fn(req,res,user);
  }catch(error){
   if(!error.status)console.error('Refuse report error:',error.message);
   res.status(error.status||500).json({error:error.status?error.message:'The record could not be saved or read. Please try again.'});
  }
 };
 // The text on a locked phone names the flight only, not the passenger.
 push?.resolvers.set('denied',(_uid,key)=>local().read(key).acknowledgedAt?null:{stage:'submitted'});
 const notify=key=>{
  const uid=push?.stationManager();if(!uid)return;
  const row=local().read(key),month=['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'][Number(row.date.slice(5,7))-1];
  push.enqueue('denied',key,'submitted',uid,{type:'denied_review',source:'denied',requestId:key,approvalStage:'submitted',title:'DENIED · '+row.flightNo+' / '+row.date.slice(8)+month+row.date.slice(2,4),body:'Submitted by '+row.submittedBy+'. Tap to review.',url:'/app-refuse.html'});
  push.flush().catch(()=>console.error('DENIED notification failed'));
 };
 app.post('/refuse-submissions',handler((req,res,user)=>{
  const {repeated,...saved}=local().put(req.body,{...user,name:nameOf(user)});
  if(!repeated)try{notify(saved.key);}catch(error){console.error('DENIED notification:',error.message);}
  res.status(201).json(saved);
 },true));
 const manager=fn=>handler((req,res,user)=>{if(!isStationManager(user,auth))throw fail('Only the station manager can open this review.',403);return fn(req,res,user);},true);
 app.get('/refuse-review/:key',manager((req,res)=>res.json({row:local().read(req.params.key)})));
 app.post('/refuse-review/:key/acknowledge',manager((req,res,user)=>res.json({row:local().acknowledge(req.params.key,user,req.body?.comment)})));
 app.get('/refuse-review/:key/photo/:index',manager((req,res)=>sendPhoto(res,local().photo(req.params.key,req.params.index))));
 app.get('/refuse-report',handler((req,res)=>res.json({rows:local().query({from:String(req.query.from||''),to:String(req.query.to||''),flight:String(req.query.flight||'')})})));
 app.post('/refuse-report/remark',handler((req,res,user)=>res.json(local().remark(req.body?.key,req.body?.remark,user.uid))));
 app.post('/refuse-report/photos',handler((req,res)=>res.json(local().addPhotos(req.body?.key,req.body?.photos))));
 app.get('/refuse-report/photo/:key/:index',handler((req,res)=>sendPhoto(res,local().photo(req.params.key,req.params.index))));
}
module.exports={createStore,mount,isStationManager,normalize,hideCards};
