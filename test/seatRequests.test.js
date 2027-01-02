const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path'),crypto=require('node:crypto');
const Database=require('better-sqlite3'),{createStore,CABINS,SEATS,DEFAULT_OPEN}=require('../seatRequests');
const id=()=>crypto.randomUUID(),lake={uid:'lake',name:'LAKE'},amy={uid:'amy',name:'Amy'},fc={uid:'fc',name:'Control'};
const NOW=new Date('2027-01-02T01:00:00Z'),DATE='2027-01-01';
const fixture=()=>createStore(new Database(':memory:'),()=>NOW);
const ask=(over={})=>({id:id(),flight:'MU0586',date:DATE,bn:'12',from:'040C',request:'61f',...over});
const status=(code,text)=>error=>error.status===code&&(!text||text.test(error.message));

test('Seat Request: the map is that of the SE picture, 32 seats are open by default',()=>{
 const count=i=>CABINS[i].rows.reduce((n,[,letters])=>n+letters.length,0);
 assert.deepEqual([count(0),count(1),count(2)],[6,52,258]);assert.equal(SEATS.size,316);assert.equal(DEFAULT_OPEN.size,32);
 assert.ok([...DEFAULT_OPEN].every(seat=>SEATS.has(seat)));assert.equal(DEFAULT_OPEN.has('1A'),false);
});
test('Seat Request: reading and deciding keep their own doors',()=>{
 const {privateApi,employeeAppApi}=require('../desktopProtection');
 for(const p of ['/seat-control','/seat-control/decide','/seat-control/seats','/seat-request-report'])assert.equal(privateApi(p),true,p);
 for(const p of ['/seat-requests','/seat-requests/mine'])assert.equal(privateApi(p),false,p);
 assert.equal(employeeAppApi('/seat-request-report','GET'),true);assert.equal(employeeAppApi('/seat-control/decide','POST'),false);assert.equal(employeeAppApi('/seat-control','GET'),false);
});
test('Seat Request: a request is saved once, and checked',()=>{
 const s=fixture(),body=ask({tag:'pay'}),saved=s.submit(body,lake);
 assert.deepEqual([saved.flight,saved.bn,saved.from,saved.to,saved.tag,saved.status],['MU586','012','40C','61F','PAY','pending']);
 assert.equal(s.submit(body,lake).repeated,true);assert.throws(()=>s.submit(body,amy),status(400));
 assert.deepEqual(s.seats('MU586',DATE).requested.map(r=>[r.seat,r.uid]),[['61F','lake']]);
 for(const [over,text] of [[{request:'40A'},/40A is closed/],[{request:'61F'},/already requested/],[{request:'61A',bn:'012'},/already has a request/]])assert.throws(()=>s.submit(ask({bn:'9',...over}),amy),status(409,text));
 for(const over of [{flight:'MU583'},{date:'2026-12-01'},{date:'x'},{bn:''},{bn:'000'},{from:''},{request:' '},{request:'61E'},{request:'40C'},{request:'x'.repeat(61)},{tag:'VIP'},{id:'x'}])assert.throws(()=>s.submit(ask({bn:'9',...over}),amy),status(400),JSON.stringify(over));
});
test('Seat Request: cancel and change free the seat and stay in the report',()=>{
 const s=fixture(),first=s.submit(ask(),lake);
 assert.throws(()=>s.cancel(first.id,amy),status(404));assert.throws(()=>s.submit(ask({request:'40A',replaces:first.id}),lake),status(409,/closed/));
 assert.equal(s.item(first.id,lake).status,'pending','the old request stays valid until the new one is sent');
 const second=s.submit(ask({request:'7D',replaces:first.id}),lake);
 assert.equal(s.item(first.id,lake).status,'changed');assert.deepEqual(s.seats('MU586',DATE).requested.map(r=>r.seat),['7D']);
 s.cancel(second.id,lake);assert.equal(s.cancel(second.id,lake).status,'cancelled');assert.equal(s.seats('MU586',DATE).requested.length,0);
 assert.throws(()=>s.decide({id:second.id,action:'approve'},fc),status(409,/cancelled/));
 const rows=s.query({from:DATE,to:DATE});assert.deepEqual(rows.map(r=>r.status).sort(),['cancelled','changed']);assert.ok(rows.every(r=>r.requestedBy==='LAKE'&&r.requestedAt&&r.closedBy==='LAKE'&&r.closedAt));
});
test('Seat Request: approving closes the seat; nobody gets a seat twice',()=>{
 const s=fixture(),a=s.submit(ask(),lake),b=s.submit(ask({bn:'20',request:'Window'}),amy);
 assert.equal(b.wish,'Window');assert.throws(()=>s.decide({id:b.id,action:'approve'},fc),status(400,/Enter the approved seat/));
 assert.throws(()=>s.decide({id:b.id,action:'approve',seat:'61F'},fc),status(409,/BN 012 is also waiting/));
 const done=s.decide({id:a.id,action:'approve'},fc);assert.deepEqual([done.status,done.seat,done.closedBy],['approved','61F','Control']);
 assert.throws(()=>s.cancel(a.id,lake),status(409,/already approved/));assert.throws(()=>s.decide({id:a.id,action:'reject'},fc),status(409));
 assert.throws(()=>s.submit(ask({bn:'21'}),amy),status(409,/closed/));assert.throws(()=>s.decide({id:b.id,action:'approve',seat:'61F'},fc),status(409,/given to BN 012/));
 assert.equal(s.decide({id:b.id,action:'approve',seat:'44A'},fc).seat,'44A');
 assert.equal(s.setSeats({flight:'MU586',date:DATE,action:'reset'},fc).open.includes('61F'),false,'a given seat stays closed');
});
test('Seat Request: Flight Control opens and closes seats of one flight',()=>{
 const s=fixture(),set=body=>new Set(s.setSeats({flight:'MU586',date:DATE,...body},fc).open);
 assert.equal(set({seats:['1A','40A'],open:true}).size,34);assert.equal(s.submit(ask({request:'40A'}),lake).to,'40A');
 assert.equal(set({seats:['61A'],open:false}).has('61A'),false);assert.equal(set({action:'close-all'}).size,0);assert.equal(set({action:'reset'}).size,32);
 assert.throws(()=>set({seats:['99A'],open:true}),status(400));assert.throws(()=>set({seats:['1A'],open:1}),status(400));
 for(const flight of ['MU9586','MU578','MU9578'])assert.equal(s.seats(flight,DATE).open.length,32);
});
test('Seat Request over HTTP: photos, sign-in, and a push to whoever asked',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-seat-'));process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');
 const db=new Database(':memory:'),sent=[],{createPushService}=require('../has/server/approvalPush');
 const push=createPushService({db,env:{},send:async(token,payload)=>sent.push({token,payload})});
 db.exec("CREATE TABLE employee_accounts(uid TEXT PRIMARY KEY,employee_id TEXT,provider TEXT,created_at TEXT);CREATE TABLE employee_avatars(employee_id TEXT,data TEXT);INSERT INTO employee_accounts VALUES('lake','e1','password','');INSERT INTO employee_avatars VALUES('e1','data:image/jpeg;base64,AA==')");
 for(const uid of ['lake','fc'])db.prepare('INSERT INTO notification_tokens VALUES(?,?,?,?,?,?,?,?,1)').run(uid,uid,id(),uid,'ios-app','','now','now');
 const express=require('express'),app=express();app.use(express.json());
 app.use((req,_res,next)=>{if(req.get('X-Test-Device'))req.desktopUser={uid:req.get('X-Test-Device'),email:'x@example.com'};next();});
 const auth={authenticate:async req=>{const uid=req.get('X-Test-User');if(!uid)throw Error('no');return {uid,email:uid+'@example.com'};},isEmployee:user=>user.uid!=='stranger'};
 const {mount,photosFrom}=require('../seatRequests');mount(app,{auth,nameOf:user=>({lake:'LAKE',fc:'Control'})[user.uid],photoOf:photosFrom(db),push});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{push.close();server.closeAllConnections();server.close();try{require('../reportSqlite').local().db.close();}catch{}db.close();fs.rmSync(dir,{recursive:true,force:true});});
 const call=async(url,headers,body)=>{const r=await fetch('http://127.0.0.1:'+server.address().port+url,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',...headers},...(body?{body:JSON.stringify(body)}:{})});return {status:r.status,data:await r.json()};};
 const user={'X-Test-User':'lake'},control={'X-Test-Device':'fc'},date=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Los_Angeles'}).format(new Date()),q='?flight=MU586&date='+date;
 assert.equal((await call('/seat-requests'+q,{})).status,401);assert.equal((await call('/seat-requests'+q,{'X-Test-User':'stranger'})).status,403);assert.equal((await call('/seat-control'+q,user)).status,401);
 const saved=(await call('/seat-requests',user,ask({date}))).data;assert.equal(saved.status,'pending');
 const state=(await call('/seat-requests'+q,user)).data;assert.equal(state.photos.lake,'data:image/jpeg;base64,AA==');assert.deepEqual((await call('/seat-requests'+q+'&known=lake',user)).data.photos,{});
 assert.equal((await call('/seat-requests/mine',user)).data.rows.length,1);
 const page=(await call('/seat-control'+q,control)).data;assert.equal(page.rows[0].requestedBy,'LAKE');assert.equal(page.map.cabins.length,3);
 assert.equal((await call('/seat-control/count',control)).data.count,1);
 assert.equal((await call('/seat-control/decide',control,{id:saved.id,action:'approve',seat:'61G'})).data.seat,'61G');
 await new Promise(r=>setTimeout(r,20));await push.flush();
 assert.deepEqual(sent.map(s=>[s.token,s.payload.title,s.payload.body,s.payload.url]),[['lake','Seat Request · BN 012','Seat 61G is approved.','/app-seat.html']]);
 const report=(await call('/seat-request-report?from='+date+'&to='+date,control)).data;assert.equal(report.rows[0].closedBy,'Control');assert.ok('fc' in report.photos);
});
