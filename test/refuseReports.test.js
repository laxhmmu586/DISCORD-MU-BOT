const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const id='0f8fad5b-d9cb-469f-a165-70867728950e';
const jpeg=Buffer.from([0xff,0xd8,0xff,0xe0,1,2,3]).toString('base64');
const form={id,date:'2026-12-29',flightNo:'mu586',passenger:'Testing/Sample',reason:'No valid visa',ticketNumber:'781-1234567890',passportNumber:'E12345678',nationality:'CHN',birthDate:'1990-01-02',passportExpiry:'2030-01-02',remark:'',recordText:'\n  1. TESTING/SAMPLE      BN001  10A  \r\nPSPT-E12345678/CHN\n',ticketText:'ETKD:TN/7811234567890\nFOP:CC/CA/4111111111111111/1230',photos:[{contentBase64:jpeg}]};
test('Refuse: reading needs an approved device, filling in only a sign-in',()=>{
 assert.match(fs.readFileSync(path.join(__dirname,'..','index.js'),'utf8'),/require\('\.\/refuseReports'\)\.mount\(app,\{push:deniedPush/);
 assert.match(fs.readFileSync(path.join(__dirname,'..','index.js'),'utf8'),/\['\/refuse-submissions', '\/refuse-report\/photos', '\/authorization-submissions', '\/authorization-report\/photos'\], express\.json\(\{limit:'170mb',verify:desktopProtection\.captureBody\}\)/);
 const {privateApi}=require('../desktopProtection');
 for(const p of ['/refuse-report','/refuse-report/remark','/refuse-report/photos','/refuse-report/photo/x/0','/authorization-report','/authorization-report/remark','/authorization-report/photos'])assert.equal(privateApi(p),true,p);
 for(const p of ['/refuse-submissions','/authorization-submissions','/authorization-list','/authorization-list/x/texts','/authorization-review/x'])assert.equal(privateApi(p),false,p);
});
test('Refuse: card numbers in the text are hidden, ticket numbers stay',()=>{
 const {hideCards}=require('../refuseReports');
 for(const [from,to] of [
  ['CC2/CA/5555555555554444/1230/ABC123','CC2/CA/5555XXXXXXXX4444/1230/ABC123'],
  ['CA5555555555554444','CA5555XXXXXXXX4444'],['555555555555444O/1230','5555XXXXXXXX444O/1230'],
  ['AX 378282246310005','AX 3782XXXXXXX0005'],['5555 5555 5555 4444','5555 XXXX XXXX 4444'],['55555555 55554444','5555XXXX XXXX4444'],
  ['FOP:CC/CA/5555555555\n|    554444/1230','FOP:CC/CA/5555XXXXXX\n|    XX4444/1230'],
 ])assert.equal(hideCards(from),to);
 for(const same of ['TKNE/7811234567890/1','TN/7811234567890 BSP-I','781-1234567890 LAX 01JAN6 05500000','4111XXXXXXXX1111','BAGTAG/3781000001/PVG','PSPT-E12345678/CHN/01JAN90','BAG 3781000001\n    3781000002','CTCM 8613800000000','NPA LAX10001 AGT10002/01JAN0900'])assert.equal(hideCards(same),same);
});
test('Refuse: the App Store review account cannot read the texts',()=>{
 const {mask,ALL_WORDS}=require('../reviewAccount'),out=JSON.stringify(mask({rows:[{recordText:'1. TESTING/SAMPLE BN001\nE12345678',ticketText:'TESTING/SAMPLE 7811234567890'}]},ALL_WORDS));
 assert.doesNotMatch(out,/TESTING|SAMPLE|E12345678|1234567890/);
});
test('Refuse forms are saved once, validated, listed and remarked',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-refuse-'));process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');delete process.env.REFUSE_PHOTOS_DIR;
 const express=require('express'),app=express();app.use(express.json());
 app.use((req,_res,next)=>{if(req.get('X-Test-Device')==='yes')req.desktopUser={uid:'reader'};next();});
 const auth={authenticate:async req=>{const who=req.get('X-Test-User');if(!who)throw Error('no');return {uid:who,email:who+'@example.com'};},isEmployee:user=>user.uid!=='stranger'};
 require('../refuseReports').mount(app,{auth});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{server.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});});
 const call=(url,{body,user,device}={})=>fetch('http://127.0.0.1:'+server.address().port+url,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',...(user?{'X-Test-User':user}:{}),...(device?{'X-Test-Device':'yes'}:{})},...(body?{body:JSON.stringify(body)}:{})});
 const send=(body,user='staff')=>call('/refuse-submissions',{body,user}).then(r=>r.status);
 assert.equal(await send(form,null),401);
 assert.equal(await send(form,'stranger'),403);
 for(const bad of [{id:'../x'},{date:'2026-02-30'},{flightNo:'CA123'},{passenger:''},{reason:''},{ticketNumber:'123'},{recordText:' \n '},{ticketText:''},{ticketText:'A'.repeat(8001)},{passportExpiry:'soon'},{photos:[{contentBase64:Buffer.from('<svg>').toString('base64')}]},{photos:Array(7).fill({contentBase64:jpeg})}])
  assert.equal(await send({...form,...bad}),400,JSON.stringify(bad));
 assert.equal(await send(form),201);assert.equal(await send(form),201,'sent again');
 assert.equal((await call('/refuse-report',{user:'staff'})).status,401);
 const rows=async query=>(await (await call('/refuse-report'+query,{device:true})).json()).rows;
 const [row,...more]=await rows('?from=2026-12-29&to=2026-12-29&flight=MU586');assert.equal(more.length,0);
 assert.equal(row.passenger,'TESTING/SAMPLE');assert.equal(row.ticketNumber,'7811234567890');assert.equal(row.photos,1);
 assert.equal(row.recordText,'  1. TESTING/SAMPLE      BN001  10A\nPSPT-E12345678/CHN');assert.equal(row.ticketText,'ETKD:TN/7811234567890\nFOP:CC/CA/4111XXXXXXXX1111/1230');assert.equal(row.submittedBy,'staff@example.com');
 assert.equal((await rows('?flight=MU583')).length,0);assert.equal((await rows('?from=2026-12-30')).length,0);
 assert.equal((await call('/refuse-report/remark',{body:{key:id,remark:'Rebooked'},device:true})).status,200);
 assert.equal((await rows(''))[0].remark,'Rebooked');
 const photo=await call(`/refuse-report/photo/${id}/0`,{device:true});assert.equal(photo.headers.get('content-type'),'image/jpeg');
 assert.equal(Buffer.from(await photo.arrayBuffer()).toString('base64'),jpeg);
 assert.equal((await call(`/refuse-report/photo/${id}/0`)).status,401);
 const add=(photos,options={device:true},key=id)=>call('/refuse-report/photos',{body:{key,photos},...options});
 assert.equal((await add([{contentBase64:jpeg}],{user:'staff'})).status,401);
 assert.equal((await add([])).status,400);assert.equal((await add([{contentBase64:jpeg}],{device:true},'nope')).status,404);
 assert.deepEqual(await (await add(Array(4).fill({contentBase64:jpeg}))).json(),{saved:true,photos:5});
 assert.equal((await call(`/refuse-report/photo/${id}/4`,{device:true})).status,200);
 assert.equal((await add(Array(6).fill({contentBase64:jpeg}))).status,400,'10 at most');
 assert.equal((await rows(''))[0].photos,5);
 for(const url of [`/refuse-report/photo/${id}/5`,`/refuse-report/photo/..%2Freports.db/0`])assert.equal((await call(url,{device:true})).status,404);
});
test('DENIED: counter and gate have a reason, late has the time at the counter',()=>{
 const {normalize}=require('../refuseReports'),late={...form,kind:'late',reason:undefined,counterTime:'10:52'};
 const row=normalize(late);
 assert.deepEqual([row.kind,row.counterTime,row.reason],['late','10:52','Late arrival at the counter']);
 for(const bad of [{counterTime:''},{counterTime:'24:00'},{counterTime:'9:5'},{kind:'soon'}])assert.throws(()=>normalize({...late,...bad}),{status:400},JSON.stringify(bad));
 for(const kind of ['counter','gate']){
  const other=normalize({...form,kind,counterTime:'10:52'});
  assert.deepEqual([other.kind,other.reason,other.counterTime],[kind,'No valid visa',undefined]);
  assert.throws(()=>normalize({...form,kind,reason:''}),{status:400});
 }
 assert.equal(normalize(form).kind,undefined,'the app of build 404');
});
test('DENIED: only the station manager is told, once, and can acknowledge',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-denied-')),Database=require('better-sqlite3'),{createPushService}=require('../has/server/approvalPush'),{createReviewers}=require('../deniedReviewers');
 delete require.cache[require.resolve('../reportSqlite')];process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');
 const db=new Database(':memory:'),sent=[],push=createPushService({db,env:{},send:async(token,payload)=>{sent.push({token,payload});}});
 db.exec('CREATE TABLE employee_accounts(uid TEXT PRIMARY KEY,employee_id TEXT NOT NULL,provider TEXT NOT NULL,created_at TEXT NOT NULL)');
 const staff={bm:{id:'1',name:'Test Manager',position:'Manager',station:'LAX',account:'MU'},sup:{id:'2',name:'Test Supervisor',position:'Supervisor',station:'LAX',account:'MU'},agent:{id:'3',name:'Test Agent',position:'CSA',station:'LAX',account:'MU'},away:{id:'4',name:'Other Manager',position:'Business Manager',station:'LAX',account:'CI'},off:{id:'5',name:'Old Supervisor',position:'Supervisor',station:'LAX',account:'MU',accountDisabled:true}};
 const people={kk:'KK@mu.com',copy:'someone@mu.com',fake:'kk@mu.com',bm:'bm@example.com',bm2:'bm2@example.com',sup:'sup@example.com',agent:'agent@example.com',away:'away@example.com',off:'off@example.com'};
 const link=uid=>staff[uid==='bm2'?'bm':uid];
 for(const uid of Object.keys(people)){if(link(uid))db.prepare('INSERT INTO employee_accounts VALUES(?,?,?,?)').run(uid,link(uid).id,'password','');db.prepare('INSERT INTO notification_tokens VALUES(?,?,?,?,?,?,?,?,1)').run('t'+uid,uid,'d'+uid,uid,'ios-app','','','');}
 for(const uid of ['kk','copy','fake'])push.addViewer({uid,email:people[uid]});
 const profiles={linked:user=>link(user.uid)||null};
 const auth={authenticate:async req=>{const who=req.get('X-Test-User');if(!who)throw Error('no');return {uid:who,email:people[who]};},isEmployee:user=>user.uid!=='fake'};
 const express=require('express'),app=express();app.use(express.json());app.use((req,_res,next)=>{if(req.get('X-Test-Device'))req.desktopUser={uid:'reader'};next();});
 require('../refuseReports').mount(app,{auth,push,reviewers:createReviewers({push,auth}),nameOf:user=>profiles.linked(user)?.name});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{server.close();push.close();db.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});});
 const call=(url,user,body)=>fetch('http://127.0.0.1:'+server.address().port+url,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',...(user==='device'?{'X-Test-Device':'yes'}:user?{'X-Test-User':user}:{})},...(body?{body:JSON.stringify(body)}:{})});
 assert.deepEqual(await (await call('/refuse-submissions','agent',form)).json(),{saved:true,key:id});
 await call('/refuse-submissions','agent',form);await push.flush();await new Promise(r=>setTimeout(r,80));
 assert.deepEqual(sent.map(item=>item.token).sort(),['kk']);
 for(const {payload} of sent){assert.equal(payload.title,'DENIED · MU586 / 29DEC26');assert.equal(payload.body,'Submitted by Test Agent. Tap to review.');assert.equal(payload.requestId,id);assert.doesNotMatch(JSON.stringify(payload),/TESTING|SAMPLE|E12345678|7811234567890/);}
 const review='/refuse-review/'+id;
 for(const [user,status] of [[null,401],['device',401],['agent',403],['away',403],['off',403],['fake',403],['bm',403],['sup',403],['copy',403],['kk',200]]){
  assert.equal((await call(review,user)).status,status,String(user));assert.equal((await call(review+'/photo/0',user)).status,status);
  if(status!==200)assert.equal((await call(review+'/acknowledge',user,{})).status,status);
 }
 for(const comment of ['x'.repeat(1001),{}])assert.equal((await call(review+'/acknowledge','kk',{comment})).status,400);
 const kk=await (await call(review+'/acknowledge','kk',{comment:' Noted.\nThanks '})).json();
 assert.equal(kk.canAcknowledge,true);assert.equal(kk.mine.comment,'Noted.\nThanks');assert.ok(kk.mine.acknowledgedAt);
 assert.deepEqual((await (await call(review+'/acknowledge','kk',{comment:'later'})).json()).mine,kk.mine,'only the first time counts');
 const [row]=(await (await call('/refuse-report','device')).json()).rows;
 assert.deepEqual(row.reviews.map(r=>[r.role,r.name,Boolean(r.acknowledgedAt),r.comment]),[['Station Manager','kk@mu.com',true,'Noted.\nThanks']]);
 assert.equal((await call('/refuse-review/nope','kk')).status,404);
 // AUTH: every employee, without an approved device; the station manager's review only.
 const list='/refuse-list?from=2026-12-01&to=2026-12-31',photo='/refuse-list/'+id+'/photo/0';
 for(const [user,status] of [[null,401],['device',401],['fake',403],['agent',200],['away',200],['copy',200]]){assert.equal((await call(list,user)).status,status,String(user));assert.equal((await call(photo,user)).status,status,String(user));}
 const listed=(await (await call(list,'agent')).json()).rows;
 assert.deepEqual(listed.map(r=>[r.key,r.passportNumber]),[[id,'E12345678']]);assert.deepEqual(listed[0].reviews.map(r=>[r.role,r.comment]),[['Station Manager','Noted.\nThanks']]);
 assert.deepEqual((await (await call('/refuse-list?from=2026-11-01&to=2026-11-30','agent')).json()).rows,[]);
 for(const dates of ['','?from=2026-12-01','?from=2026-12-31&to=2026-12-01'])assert.equal((await call('/refuse-list'+dates,'agent')).status,400,dates);
 // The other icons of AUTH: the Authorization Report, for the same people.
 const reports=require('../reportSqlite').local();reports.db.prepare("INSERT OR IGNORE INTO report_meta VALUES('imported','test')").run();
 reports.put('psmMsg',[{key:'p1',date:'2026-12-29',flightNo:'MU586',passenger:'TESTING/SAMPLE',bn:'001',seat:'31A',type:'ASVC SEAT/PDUG',detail:'SEAT'},{key:'p2',date:'2026-11-29',flightNo:'MU586',passenger:'TESTING/OTHER',bn:'002',seat:'32A',type:'MSG',detail:'MSG'}]);
 for(const [user,status] of [[null,401],['device',401],['fake',403],['agent',200],['away',200]])assert.equal((await call('/auth-list?from=2026-12-01&to=2026-12-31',user)).status,status,String(user));
 assert.deepEqual((await (await call('/auth-list?from=2026-12-01&to=2026-12-31','agent')).json()).rows.map(r=>r.passenger),['TESTING/SAMPLE']);
 for(const dates of ['','?from=2026-12-01','?from=2026-12-31&to=2026-12-01','?from=x&to=y'])assert.equal((await call('/auth-list'+dates,'agent')).status,400,dates);
 // A form of their own: nobody.
 sent.length=0;const own='2f8fad5b-d9cb-469f-a165-70867728950e';await call('/refuse-submissions','kk',{...form,id:own});await push.flush();await new Promise(r=>setTimeout(r,80));
 assert.deepEqual(sent.map(item=>item.token).sort(),[]);
 assert.deepEqual((await (await call('/refuse-report','device')).json()).rows.find(r=>r.key===own).reviews.map(r=>r.role),[]);
 assert.equal((await (await call('/refuse-review/'+own,'kk')).json()).canAcknowledge,false);assert.equal((await call('/refuse-review/'+own+'/acknowledge','kk',{})).status,403);
 const next='1f8fad5b-d9cb-469f-a165-70867728950e';db.exec('DELETE FROM notification_viewers');
 assert.equal((await call('/refuse-submissions','agent',{...form,id:next})).status,201);
 assert.equal((await (await call('/refuse-report','device')).json()).rows.find(r=>r.key===next).reviews[0].role,'Station Manager','listed before the first sign-in too');
});
test('DENIED: the station manager can register an iPhone without an employee record, other @mu.com logins cannot',async t=>{
 const Database=require('better-sqlite3'),{registerPush}=require('../has/server/approvalPush'),db=new Database(':memory:'),app=require('express')();
 const users={listed:{uid:'listed',email:'kk@mu.com'},guest:{uid:'guest',email:'kk@mu.com'},other:{uid:'other',email:'x@mu.com'}};
 const service=registerPush(app,{employees:{db},profiles:{linked:()=>null},authenticate:async req=>users[req.get('X-Test-User')],isEmployee:user=>user.uid!=='guest',env:{}});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>{server.close();service.close();db.close();});
 const register=user=>fetch('http://127.0.0.1:'+server.address().port+'/notification-api/device',{method:'POST',headers:{'Content-Type':'application/json','X-Test-User':user},body:JSON.stringify({deviceId:id,token:'t'.repeat(30),platform:'ios-app'})}).then(r=>r.status);
 assert.equal(await register('guest'),403);assert.equal(await register('other'),403);assert.deepEqual(service.viewers(),[]);
 assert.equal(await register('listed'),200);assert.deepEqual(service.viewers(),[{uid:'listed',email:'kk@mu.com'}]);
});
test('AUTH: an authorization goes without record and ticket, which are added later once',async t=>{
 const {normalizeAuthorization}=require('../refuseReports');
 assert.throws(()=>normalizeAuthorization({...form,reason:' '}),{status:400});assert.equal(normalizeAuthorization({...form,kind:'gate'}).kind,undefined);
 assert.match(normalizeAuthorization(form).ticketText,/4111XXXXXXXX1111/);
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-authorization-'));delete require.cache[require.resolve('../reportSqlite')];process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');
 const express=require('express'),app=express(),queued=[];app.use(express.json());app.use((req,_res,next)=>{if(req.get('X-Test-Device'))req.desktopUser={uid:'reader'};next();});
 const push={resolvers:new Map(),enqueue:(...args)=>queued.push(args),flush:async()=>{}},person={id:'station-manager',name:'kk@mu.com',role:'Station Manager',reviews:true};
 const auth={authenticate:async req=>{const who=req.get('X-Test-User');if(!who)throw Error('no');return {uid:who,email:who+'@example.com'};},isEmployee:user=>user.uid!=='stranger'};
 require('../refuseReports').mount(app,{auth,push,reviewers:{of:user=>user.uid==='kk'?person:null,all:()=>[{...person,uids:['kk']}]},nameOf:user=>'Test '+user.uid});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{server.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});});
 const call=async(url,user,body)=>{const r=await fetch('http://127.0.0.1:'+server.address().port+url,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',...(user==='device'?{'X-Test-Device':'yes'}:user?{'X-Test-User':user}:{})},...(body?{body:JSON.stringify(body)}:{})});return {status:r.status,data:r.headers.get('content-type')?.includes('json')?await r.json():null};};
 const {recordText,ticketText,...bare}=form,dates='?from=2026-12-01&to=2026-12-31',texts='/authorization-list/'+id+'/texts';
 assert.equal((await call('/authorization-submissions','agent',bare)).status,201);
 assert.deepEqual(queued.map(([source,key,,uid,payload])=>[source,key,uid,payload.type,payload.title,payload.url]),[['authorization',id,'kk','authorization_review','AUTH · MU586 / 29DEC26','/app-authorization.html']]);
 assert.deepEqual(push.resolvers.get('authorization')('kk',id),{stage:'submitted'});
 assert.equal((await call('/refuse-submissions','agent',bare)).status,400,'DENIED still needs both');
 assert.deepEqual((await call('/refuse-list'+dates,'agent')).data.rows,[],'apart from DENIED');
 const row=async()=>(await call('/authorization-list'+dates,'other')).data.rows[0];
 assert.equal((await row()).recordText,undefined);assert.equal((await call('/authorization-list/'+id+'/photo/0','other')).status,200);
 for(const [user,status] of [[null,401],['device',401],['stranger',403]])assert.equal((await call(texts,user,{recordText})).status,status);
 assert.equal((await call(texts,'other',{recordText:' '})).status,400);assert.equal((await call('/authorization-list/nope/texts','other',{recordText})).status,404);assert.equal((await call('/refuse-list/'+id+'/texts','other',{recordText})).status,404);
 const added=await call(texts,'other',{ticketText,reason:'changed'});assert.equal(added.status,200);assert.match(added.data.row.ticketText,/4111XXXXXXXX1111/);assert.equal(added.data.row.reason,'No valid visa');
 assert.equal((await call(texts,'other',{ticketText})).status,200,'sent again');
 assert.equal((await call(texts,'other',{recordText,ticketText:'OTHER'})).status,409);assert.equal((await row()).recordText,undefined,'nothing of a refused one');
 assert.equal((await call(texts,'agent',{recordText})).status,200);
 const full=await row();assert.equal(full.ticketTextBy,'Test other');assert.equal(full.recordTextBy,'Test agent');assert.match(full.recordText,/BN001/);
 assert.equal((await call('/authorization-report/remark','device',{key:id,remark:'Noted'})).status,200);assert.equal((await call('/authorization-report/photos','device',{key:id,photos:form.photos})).data.photos,2);
 assert.equal((await call('/authorization-review/'+id,'agent')).status,403);
 assert.ok((await call('/authorization-review/'+id+'/acknowledge','kk',{comment:'OK'})).data.mine.acknowledgedAt);assert.equal(push.resolvers.get('authorization')('kk',id),null);
 const last=await row();assert.deepEqual([last.remark,last.photos,last.reviews[0].comment],['Noted',2,'OK']);
});
