'use strict';
// Refuse: passengers we did not let board. Staff fill in the form in the app (sign-in only);
// reading them in Report needs an approved device (desktopProtection.js). In AUTH and in a review every
// reader is signed in, without one.
// Authorizations are the same form for a passenger who was authorized: no kind, and the record and the
// ticket may be left out and added later in AUTH. They have tables, photos and addresses of their own.
const FORMS={
 refuse:{name:'refuse',title:'DENIED',source:'denied',type:'denied_review',url:'/app-refuse.html',normalize},
 authorization:{name:'authorization',title:'AUTH',source:'authorization',type:'authorization_review',url:'/app-authorization.html',normalize:normalizeAuthorization},
};
const fs=require('node:fs'),path=require('node:path');
const MAX_PHOTOS=6,MAX_RECORD_PHOTOS=10,MAX_BYTES=20*1024*1024,MAX_TEXT=8000;
const fail=(message,status=400)=>Object.assign(Error(message),{status});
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
// The form has three kinds: denied at the counter or at the gate, with a reason; or late, with the time
// at the counter. A form of an app before that has no kind, and a reason.
const LATE_REASON='Late arrival at the counter';
function kindOf(body){
 const kind=String(body.kind||'');
 if(!['','counter','late','gate'].includes(kind))throw fail('Choose Counter, Late or Gate.');
 if(kind!=='late')return kind?{kind}:null;
 const counterTime=String(body.counterTime||'');
 if(!/^([01]\d|2[0-3]):[0-5]\d$/.test(counterTime))throw fail('The time at the counter is required.');
 return {kind,counterTime,reason:LATE_REASON};
}
function passengerOf(body){
 const row={key:String(body.id||'').toLowerCase(),date:String(body.date||''),flightNo:text(body.flightNo,10).toUpperCase().replace(/\s/g,''),passenger:text(body.passenger,160).toUpperCase(),
  reason:text(body.reason,500),ticketNumber:text(body.ticketNumber,40).replace(/[\s-]/g,''),
  passportNumber:text(body.passportNumber,20).toUpperCase().replace(/\s/g,''),nationality:text(body.nationality,3).toUpperCase(),birthDate:String(body.birthDate||''),passportExpiry:String(body.passportExpiry||''),remark:text(body.remark,1000)};
 if(!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(row.key))throw fail('Invalid form id.');
 if(!validDate(row.date))throw fail('A valid flight date is required.');
 if(!/^MU\d{3,4}$/.test(row.flightNo))throw fail('Invalid flight number.');
 if(row.ticketNumber&&!/^\d{13}$/.test(row.ticketNumber))throw fail('A ticket number has 13 digits.');
 for(const day of [row.birthDate,row.passportExpiry])if(day&&!validDate(day))throw fail('Invalid passport date.');
 return row;
}
function withReason(row){
 if(!row.passenger||!row.reason)throw fail('Passenger name and reason are required.');
 return row;
}
function normalize(body){
 return withReason({...passengerOf(body),...kindOf(body),recordText:screenText(body.recordText,'record'),ticketText:screenText(body.ticketText,'ticket')});
}
const hasText=value=>Boolean(String(value??'').trim());
// The texts that were taken, by their names.
function textsOf(body){
 const texts={};
 for(const [field,label] of [['recordText','record'],['ticketText','ticket']])if(hasText(body[field]))texts[field]=screenText(body[field],label);
 return texts;
}
function normalizeAuthorization(body){return withReason({...passengerOf(body),...textsOf(body)});}
function readPhotos(input){
 if(input===undefined||input===null)return [];
 if(!Array.isArray(input)||input.length>MAX_PHOTOS)throw fail(`Use no more than ${MAX_PHOTOS} photos.`);
 return input.map(item=>{const data=Buffer.from(String(item?.contentBase64||''),'base64');if(!data.length||data.length>MAX_BYTES||!photoType(data))throw fail('Photos must be JPEG or PNG, 20 MB each at most.');return data;});
}
function createStore(raw,folder,form=FORMS.refuse){
 // The statements below name the tables of DENIED.
 const own=sql=>sql.replaceAll('refuse_',form.name+'_');
 const db={exec:sql=>raw.exec(own(sql)),prepare:sql=>raw.prepare(own(sql)),transaction:fn=>raw.transaction(fn)};
 db.exec(`CREATE TABLE IF NOT EXISTS refuse_reports(key TEXT PRIMARY KEY,date TEXT NOT NULL,flight TEXT NOT NULL,data TEXT NOT NULL,remark TEXT NOT NULL DEFAULT '',photos INTEGER NOT NULL DEFAULT 0,actor TEXT NOT NULL,submitted_by TEXT NOT NULL,submitted_at TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS refuse_reports_date ON refuse_reports(date,flight);
 CREATE TABLE IF NOT EXISTS refuse_changes(id INTEGER PRIMARY KEY,record_key TEXT NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL,before_remark TEXT NOT NULL,after_remark TEXT NOT NULL);
 CREATE TABLE IF NOT EXISTS refuse_reviews(record_key TEXT NOT NULL,person TEXT NOT NULL,role TEXT NOT NULL,name TEXT NOT NULL,acknowledged_at TEXT NOT NULL DEFAULT '',comment TEXT NOT NULL DEFAULT '',PRIMARY KEY(record_key,person));`);
 const get=db.prepare('SELECT * FROM refuse_reports WHERE key=?');
 // Who was asked to review the form, and whether they acknowledged it.
 const reviews=db.prepare('SELECT role,name,acknowledged_at AS acknowledgedAt,comment FROM refuse_reviews WHERE record_key=? ORDER BY rowid');
 const addReviewer=db.prepare('INSERT INTO refuse_reviews(record_key,person,role,name) VALUES(?,?,?,?) ON CONFLICT(record_key,person) DO UPDATE SET role=excluded.role,name=CASE WHEN excluded.name<>\'\' THEN excluded.name ELSE name END');
 const view=r=>({key:r.key,date:r.date,flightNo:r.flight,...JSON.parse(r.data),remark:r.remark,photos:r.photos,submittedBy:r.submitted_by,submittedAt:r.submitted_at,reviews:reviews.all(r.key)});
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
 function put(body,user,people=[]){
  const row=form.normalize(body||{}),photos=readPhotos(body.photos);
  // The phone sends a form again after a lost answer: the same id is the same record.
  if(get.get(row.key))return {saved:true,key:row.key,repeated:true};
  const written=save(row.key,0,photos);
  try{
   const {key,date,flightNo,remark,...data}=row;
   db.transaction(()=>{for(const person of people)if(person.reviews)addReviewer.run(key,person.id,person.role,person.name);
   db.prepare('INSERT INTO refuse_reports VALUES(?,?,?,?,?,?,?,?,?)').run(key,date,flightNo,JSON.stringify(data),remark,photos.length,String(user.uid),text(user.name||user.email,160),new Date().toISOString());})();
  }catch(error){discard(written);throw error;}
  return {saved:true,key:row.key};
 }
 function query({from='',to='',flight=''}={}){
  if(from&&!validDate(from)||to&&!validDate(to)||from&&to&&from>to)throw fail('Invalid date range.');
  return db.prepare("SELECT * FROM refuse_reports WHERE (?='' OR date>=?) AND (?='' OR date<=?) AND (?='' OR flight=?) ORDER BY date DESC,submitted_at DESC").all(from,from,to,to,flight,flight)
   .map(view);
 }
 function read(key){const row=get.get(String(key||'').toLowerCase());if(!row)throw fail('Record not found.',404);return view(row);}
 const actor=key=>{const {key:id}=read(key);return get.get(id).actor;};
 // What this person did with the form.
 const reviewOf=(key,person)=>db.prepare('SELECT acknowledged_at AS acknowledgedAt,comment FROM refuse_reviews WHERE record_key=? AND person=?').get(String(key).toLowerCase(),person.id)||{acknowledgedAt:'',comment:''};
 // Only the first time counts. The comment is optional.
 function acknowledge(key,person,comment=''){
  if(typeof comment!=='string'||comment.length>1000)throw fail('A comment has up to 1000 characters.');
  const {key:id}=read(key);
  db.transaction(()=>{
   addReviewer.run(id,person.id,person.role,person.name);
   db.prepare("UPDATE refuse_reviews SET acknowledged_at=?,comment=? WHERE record_key=? AND person=? AND acknowledged_at=''").run(new Date().toISOString(),comment.replace(/\r\n?/g,'\n').replace(/[\u0000-\u0009\u000b-\u001f\u007f]/g,' ').trim(),id,person.id);
  })();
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
 // The record or the ticket of a saved form that has none yet. What is there is never replaced.
 function addTexts(key,body,by){
  const texts=textsOf(body||{});if(!Object.keys(texts).length)throw fail('Take a photo of the record or the ticket.');
  return db.transaction(()=>{
   const row=get.get(String(key||'').toLowerCase());if(!row)throw fail('Record not found.',404);
   const data=JSON.parse(row.data),at=new Date().toISOString();
   for(const [field,value] of Object.entries(texts)){
    if(data[field]===value)continue; // sent again after a lost answer
    if(data[field])throw fail('This was already added. Refresh AUTH to see it.',409);
    Object.assign(data,{[field]:value,[field+'By']:by,[field+'At']:at});
   }
   db.prepare('UPDATE refuse_reports SET data=? WHERE key=?').run(JSON.stringify(data),row.key);
   return {saved:true,row:view(get.get(row.key))};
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
 return {put,query,read,actor,reviewOf,acknowledge,remark,addTexts,addPhotos,photo};
}
const sendPhoto=(res,data)=>res.type(photoType(data)).set('X-Content-Type-Options','nosniff').send(data);
function mount(app,options){for(const form of Object.values(FORMS))mountForm(app,form,options);}
function mountForm(app,form,{auth=require('./has/server/pbbAuth'),nameOf=()=>'',push,reviewers}={}){
 const base='/'+form.name;
 let store;
 const local=()=>{
  if(store)return store;
  const db=require('./reportSqlite').local().db;
  return store=createStore(db,process.env[form.name.toUpperCase()+'_PHOTOS_DIR']||path.join(path.dirname(db.name),form.name+'-photos'),form);
 };
 const handler=(fn,signIn)=>async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{
   const user=signIn?await auth.authenticate(req).catch(()=>null):req.desktopUser;
   if(!user?.uid)throw fail('Employee sign-in required.',401);
   if(signIn&&!auth.isEmployee(user))throw fail('Only employees can use this form.',403);
   await fn(req,res,user);
  }catch(error){
   if(!error.status)console.error(form.title+' report error:',error.message);
   res.status(error.status||500).json({error:error.status?error.message:'The record could not be saved or read. Please try again.'});
  }
 };
 // Not sent any more once the person has acknowledged the form.
 push?.resolvers.set(form.source,(uid,key)=>{const person=reviewers.all().find(item=>item.uids.includes(uid));return person&&local().read(key)&&!local().reviewOf(key,person).acknowledgedAt?{stage:'submitted'}:null;});
 // The text on a locked phone names the flight only, not the passenger.
 const notify=(key,people)=>{
  const row=local().read(key),month=['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'][Number(row.date.slice(5,7))-1];
  const title=form.title+' · '+row.flightNo+' / '+row.date.slice(8)+month+row.date.slice(2,4);
  for(const person of people)for(const uid of person.uids)push.enqueue(form.source,key,'submitted',uid,{type:form.type,source:form.source,requestId:key,approvalStage:'submitted',title,body:'Submitted by '+row.submittedBy+'. Tap to review.',url:form.url});
  push.flush().catch(()=>console.error(form.title+' notification failed'));
 };
 // Nobody reviews a form of their own.
 app.post(base+'-submissions',handler((req,res,user)=>{
  let people=[];try{const own=reviewers?.of(user)?.id;people=(reviewers?.all()||[]).filter(person=>person.id!==own);}catch(error){console.error(form.title+' reviewers:',error.message);}
  const {repeated,...saved}=local().put(req.body,{...user,name:nameOf(user)},people);
  if(!repeated&&push)try{notify(saved.key,people);}catch(error){console.error(form.title+' notification:',error.message);}
  res.status(201).json(saved);
 },true));
 // Read by the station manager, signed in, without an approved device. A form of their own cannot be acknowledged.
 const reader=fn=>handler((req,res,user)=>{const person=reviewers?.of(user);if(!person)throw fail('Only the station manager reviews this form. You can read it in Auth.',403);const actor=local().actor(req.params.key);
  return fn(req,res,actor===user.uid||reviewers.of({uid:actor})?.id===person.id?{...person,reviews:false}:person);},true);
 const answer=(key,person)=>{const {reviews,...row}=local().read(key);return person.reviews?{row,canAcknowledge:true,mine:local().reviewOf(key,person),reviews}:{row,canAcknowledge:false};};
 app.get(base+'-review/:key',reader((req,res,person)=>res.json(answer(req.params.key,person))));
 app.post(base+'-review/:key/acknowledge',reader((req,res,person)=>{if(!person.reviews)throw fail('Nobody reviews a form of their own.',403);local().acknowledge(req.params.key,person,req.body?.comment);res.json(answer(req.params.key,person));}));
 app.get(base+'-review/:key/photo/:index',reader((req,res)=>sendPhoto(res,local().photo(req.params.key,req.params.index))));
 // The AUTH page of the app: every signed-in employee reads the forms there, without an approved device.
 // One stretch of dates at a time, and of the reviews only the station manager's.
 app.get(base+'-list',handler((req,res)=>{
  const from=String(req.query.from||''),to=String(req.query.to||'');
  if(!from||!to)throw fail('Choose the dates.');
  res.json({rows:local().query({from,to}).map(row=>({...row,reviews:row.reviews.filter(review=>review.role==='Station Manager')}))});
 },true));
 if(form===FORMS.authorization)app.post(base+'-list/:key/texts',handler((req,res,user)=>{
  const {row,...saved}=local().addTexts(req.params.key,req.body,text(nameOf(user)||user.name||user.email,160));
  res.json({...saved,row:{...row,reviews:row.reviews.filter(review=>review.role==='Station Manager')}});
 },true));
 // INVOL, ASVC and PSM/MSG of that page: the rows of the Authorization Report. Remarks are written in Report.
 if(form===FORMS.refuse)app.get('/auth-list',handler((req,res)=>{
  const from=String(req.query.from||''),to=String(req.query.to||'');
  if(!validDate(from)||!validDate(to)||from>to)throw fail('Choose the dates.');
  res.json({rows:require('./reportSqlite').local().query('psmMsg',{from,to})});
 },true));
 // A photo cannot be masked for the App Store review account.
 app.get(base+'-list/:key/photo/:index',handler((req,res)=>{if(req.reviewAccount)throw fail('Photo not found.',404);sendPhoto(res,local().photo(req.params.key,req.params.index));},true));
 app.get(base+'-report',handler((req,res)=>res.json({rows:local().query({from:String(req.query.from||''),to:String(req.query.to||''),flight:String(req.query.flight||'')})})));
 app.post(base+'-report/remark',handler((req,res,user)=>res.json(local().remark(req.body?.key,req.body?.remark,user.uid))));
 app.post(base+'-report/photos',handler((req,res)=>res.json(local().addPhotos(req.body?.key,req.body?.photos))));
 app.get(base+'-report/photo/:key/:index',handler((req,res)=>sendPhoto(res,local().photo(req.params.key,req.params.index))));
}
module.exports={createStore,mount,normalize,normalizeAuthorization,hideCards};
