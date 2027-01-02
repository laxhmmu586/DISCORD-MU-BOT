const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path'),crypto=require('node:crypto');
const Database=require('better-sqlite3'),{createStore,CABINS,SEATS,DEFAULT_OPEN}=require('../seatRequests');
const id=()=>crypto.randomUUID(),lake={uid:'lake',name:'LAKE'},amy={uid:'amy',name:'Amy'},fc={uid:'fc',name:'Control'};
const NOW=new Date('2027-01-02T01:00:00Z'),DATE='2027-01-01';
const fixture=()=>{const db=new Database(':memory:'),s=createStore(db,()=>NOW);
 // A request in words, as the app could send before LAKE allowed only seat numbers.
 return {...s,words:(body,user)=>{const row=s.submit(ask({request:'32L',...body}),user);db.prepare("UPDATE seat_requests SET seat_to='',wish='Window' WHERE id=?").run(row.id);return s.item(row.id,user);}};};
const ask=(over={})=>({id:id(),flight:'MU0586',date:DATE,bn:'12',from:'040C',request:'61f',...over});
const status=(code,text)=>error=>error.status===code&&(!text||text.test(error.message));

test('seats that are checked in or pre-assigned in the newest eTerm seat map cannot be requested',()=>{
 const s=fixture(),send=(time,taken,flight='MU586',locked=[])=>s.terminal({flight,date:DATE,at:DATE+' '+time,taken,locked}),open=()=>s.seats('MU586',DATE).open;
 send('09:00:00',['61F','62A']);assert.ok(!open().includes('61F')&&open().includes('61G'));assert.ok(s.control('MU586',DATE).open.includes('61F'),'the setting stays');
 assert.throws(()=>s.submit(ask({request:'61F'}),lake),status(409,/Seat 61F is already taken/));
 send('08:00:00',[]);assert.ok(!open().includes('61F'),'an older map changes nothing');send('09:30:00',['61G'],'MU578');assert.ok(open().includes('61G'),'each flight has its own');
 send('10:00:00',['61G']);assert.ok(open().includes('61F')&&!open().includes('61G'));assert.equal(s.submit(ask({request:'61F'}),lake).to,'61F');
 assert.throws(()=>s.terminal({flight:'MU586',date:DATE,at:DATE+' 11:00:00',taken:['99Z'],locked:[]}),status(400,/Invalid seat map/));assert.throws(()=>send('later',[]),status(400,/Invalid seat map/));
});
test('a locked seat can be requested, in eTerm or with the yellow lock, until Flight Control closes it',()=>{
 const s=fixture(),set=body=>s.setSeats({flight:'MU586',date:DATE,...body},fc),open=()=>s.seats('MU586',DATE).open;
 s.terminal({flight:'MU586',date:DATE,at:DATE+' 09:00:00',taken:[],locked:['37A','37B','37C']});assert.ok(['37A','37B','37C'].every(seat=>open().includes(seat)));
 const map=s.control('MU586',DATE);assert.ok(map.open.includes('37A'));
 set({seats:['37A'],open:false});set({seats:['37B'],mark:'blocked'});set({seats:['37C'],mark:''});assert.ok(!['37A','37B','37C'].some(seat=>open().includes(seat)),'clicked closed, red X, lock taken off');
 s.terminal({flight:'MU586',date:DATE,at:DATE+' 10:00:00',taken:[],locked:['37A','37B','37C']});assert.ok(!['37A','37B','37C'].some(seat=>open().includes(seat)),'the next SE changes none of it');
 set({seats:['40A','37A'],mark:'lock'});assert.ok(open().includes('40A')&&open().includes('37A'));assert.ok(!set({seats:['40A'],mark:''}).open.includes('40A'));
 const row=s.submit(ask({request:'37A'}),lake);assert.equal(s.decide({id:row.id,action:'approve'},fc).seat,'37A');assert.ok(!open().includes('37A'));assert.ok(!set({seats:['37A'],mark:''}).open.includes('37A'),'a given seat stays closed');
});
test('the crew seats of one flight are saved as the default of every flight',()=>{
 const s=fixture(),set=(body,flight='MU586')=>s.setSeats({flight,date:DATE,...body},fc),other=()=>s.control('MU9586',DATE);
 set({seats:['32C','61J','74C'],mark:'crew'});set({seats:['74A'],mark:'broken'});assert.deepEqual(other().marks,{},'not before it is saved');
 assert.deepEqual(set({action:'crew-default'}).crewDefault,['32C','61J','74C']);assert.deepEqual(other().marks,{'32C':'crew','61J':'crew','74C':'crew'},'crew only');
 assert.ok(!other().open.includes('32C'));assert.throws(()=>s.submit(ask({flight:'MU9586',request:'32C'}),lake),status(409));
 set({seats:['74C'],mark:''},'MU9586');set({seats:['61J'],mark:'lock'},'MU9586');assert.deepEqual(other().marks,{'32C':'crew','61J':'lock'},'one flight can differ');assert.ok(other().open.includes('61J'));
 assert.deepEqual(s.control('MU586',DATE).marks,{'32C':'crew','61J':'crew','74C':'crew','74A':'broken'});
 const row=s.submit(ask({flight:'MU578',request:'61A'}),lake);s.decide({id:row.id,action:'approve'},fc);set({seats:['61A'],mark:'crew'});set({action:'crew-default'});
 assert.equal(s.control('MU578',DATE).marks['61A'],undefined,'a given seat stays given');assert.equal(other().marks['61A'],'crew');
 set({seats:['32C','61J','74C','61A'],mark:''});assert.deepEqual(set({action:'crew-default'}).crewDefault,[],'no crew seat, no default');
});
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
 for(const over of [{flight:'MU583'},{date:'2026-12-01'},{date:'x'},{bn:''},{bn:'000'},{from:''},{request:' '},{request:'61E'},{request:'40C'},{request:'Window'},{request:'61F please'},{request:'61'},{tag:'VIP'},{id:'x'}])assert.throws(()=>s.submit(ask({bn:'9',...over}),amy),status(400),JSON.stringify(over));
});
test('Seat Request: cancel and change free the seat and stay in the report',()=>{
 const s=fixture(),first=s.submit(ask(),lake);
 assert.throws(()=>s.cancel(first.id,amy),status(404));assert.throws(()=>s.submit(ask({request:'40A',replaces:first.id}),lake),status(409,/closed/));
 assert.equal(s.item(first.id,lake).status,'pending','the old request stays valid until the new one is sent');
 const second=s.submit(ask({request:'61K',replaces:first.id}),lake);
 assert.equal(s.item(first.id,lake).status,'changed');assert.deepEqual(s.seats('MU586',DATE).requested.map(r=>r.seat),['61K']);
 s.cancel(second.id,lake);assert.equal(s.cancel(second.id,lake).status,'cancelled');assert.equal(s.seats('MU586',DATE).requested.length,0);
 assert.throws(()=>s.decide({id:second.id,action:'approve'},fc),status(409,/cancelled/));
 const rows=s.query({from:DATE,to:DATE});assert.deepEqual(rows.map(r=>r.status).sort(),['cancelled','changed']);assert.ok(rows.every(r=>r.requestedBy==='LAKE'&&r.requestedAt&&r.closedBy==='LAKE'&&r.closedAt));
});
test('Seat Request: approving closes the seat; nobody gets a seat twice',()=>{
 const s=fixture(),a=s.submit(ask(),lake),b=s.words({bn:'20'},amy);
 assert.equal(b.wish,'Window');assert.throws(()=>s.decide({id:b.id,action:'approve'},fc),status(400,/Enter the approved seat/));
 assert.throws(()=>s.decide({id:b.id,action:'approve',seat:'61F'},fc),status(409,/BN 012 is also waiting/));
 const done=s.decide({id:a.id,action:'approve'},fc);assert.deepEqual([done.status,done.seat,done.closedBy],['approved','61F','Control']);
 assert.throws(()=>s.cancel(a.id,lake),status(409,/already approved/));assert.throws(()=>s.decide({id:a.id,action:'reject'},fc),status(409));
 assert.throws(()=>s.submit(ask({bn:'21'}),amy),status(409,/closed/));assert.throws(()=>s.decide({id:b.id,action:'approve',seat:'61F'},fc),status(409,/given to BN 012/));
 assert.equal(s.decide({id:b.id,action:'approve',seat:'44A'},fc).seat,'44A');
 assert.equal(s.setSeats({flight:'MU586',date:DATE,action:'reset'},fc).open.includes('61F'),false,'a given seat stays closed');
});
test('Seat Request: another seat is offered, held, and given only after a yes',()=>{
 const s=fixture(),a=s.submit(ask(),lake),offer=(row,seat)=>s.decide({id:row.id,action:'offer',seat},fc);
 assert.throws(()=>s.decide({id:a.id,action:'approve',seat:'62A'},fc),status(409,/Offer it first/));
 for(const [seat,text] of [['',/Enter the seat/],['61F',/Approve it/],['40C',/current seat/],['99A',/does not exist/]])assert.throws(()=>offer(a,seat),status(400,text));
 const first=offer(a,'62a');assert.deepEqual([first.status,first.offer,first.offerState,first.offeredBy],['pending','62A','open','Control']);
 assert.equal(s.stage('lake',a.id),'offer-'+first.offerId);assert.equal(s.stage('amy',a.id),null);
 assert.deepEqual(s.seats('MU586',DATE).requested.map(r=>r.seat),['61F','62A'],'the offered seat is held');
 s.setSeats({flight:'MU586',date:DATE,seats:['62A'],open:true},fc);assert.throws(()=>s.submit(ask({bn:'20',request:'62A'}),amy),status(409,/already requested/));
 const b=s.words({bn:'20'},amy);assert.throws(()=>offer(b,'62A'),status(409,/BN 012/));assert.throws(()=>s.decide({id:b.id,action:'approve',seat:'62A'},fc),status(409,/BN 012/));
 for(const body of [{action:'approve'},{action:'offer',seat:'62C'}])assert.throws(()=>s.decide({id:a.id,...body},fc),status(409,/Withdraw the offer/));
 // Withdrawn, and another one: the phone may still show the first.
 assert.equal(s.decide({id:a.id,action:'withdraw'},fc).offerState,'withdrawn');assert.equal(s.stage('lake',a.id),null);
 assert.throws(()=>s.answer(a.id,{accept:true,offerId:first.offerId},lake),status(409,/no longer valid/));
 const second=offer(a,'62C'),yes={accept:true,offerId:second.offerId};
 assert.throws(()=>s.answer(a.id,{accept:true,offerId:first.offerId},lake),status(409));assert.throws(()=>s.answer(a.id,yes,amy),status(404));assert.throws(()=>s.answer(a.id,{offerId:second.offerId},lake),status(400));
 const done=s.answer(a.id,yes,lake);assert.deepEqual([done.status,done.seat,done.closedBy,done.offerState],['approved','62C','Control','accepted']);
 assert.equal(s.answer(a.id,yes,lake).seat,'62C','sent twice');assert.throws(()=>s.answer(a.id,{...yes,accept:false},lake),status(409,/already approved/));
 assert.equal(s.seats('MU586',DATE).open.includes('62C'),false);assert.equal(s.pending().length,1);
 // No: the seat is free again, and the request is closed.
 const no=s.answer(b.id,{accept:false,offerId:offer(b,'62D').offerId},amy);assert.deepEqual([no.status,no.closedBy,no.offer],['declined','Amy','62D']);
 assert.equal(s.seats('MU586',DATE).requested.length,0);assert.equal(s.submit(ask({bn:'20',request:'61F'}),amy).status,'pending');
});
test('Seat Request: a cancel, change or rejection ends an open offer',()=>{
 const s=fixture(),start=()=>{const row=s.submit(ask(),lake);s.decide({id:row.id,action:'offer',seat:'62A'},fc);return row;};
 const a=start();assert.equal(s.cancel(a.id,lake).offerState,'declined');
 const b=start();s.submit(ask({request:'61K',replaces:b.id}),lake);assert.equal(s.item(b.id,lake).offerState,'declined');s.cancel(s.pending()[0].id,lake);
 const c=start();assert.deepEqual([s.decide({id:c.id,action:'reject'},fc).status,s.item(c.id,lake).offerState,s.stage('lake',c.id)],['rejected','withdrawn','rejected']);
});
test('My Requests shows only the flights of today in Los Angeles',()=>{
 const at=new Date(NOW),s=createStore(new Database(':memory:'),()=>at),day=n=>new Date(Date.parse(DATE)+n*86400000).toISOString().slice(0,10);
 for(const n of [-1,0,1])s.submit(ask({bn:String(20+n),date:day(n),request:'61'+'ABC'[n+1]}),lake);
 const shown=()=>s.mine(lake).map(row=>row.date);assert.deepEqual(shown(),[DATE]);assert.equal(s.mine(amy).length,0);
 at.setTime(at.getTime()+86400000);assert.deepEqual(shown(),[day(1)]);assert.equal(s.query({from:day(-1),to:day(1)}).length,3,'the report keeps them');
});
test('Seat Request: only seats of the cabin that the passenger sits in',()=>{
 const s=fixture(),no=(from,request,text)=>assert.throws(()=>s.submit(ask({bn:'9',from,request}),lake),status(400,text));
 s.setSeats({flight:'MU586',date:DATE,seats:['1A','2A'],open:true},fc);
 no('40C','7D',/Seat 7D is in Business Class\. Only Economy Class seats/);no('40C','1A',/First Class/);no('10A','61F',/Only Business Class/);no('10A','2A',/First Class/);no('1L','7D',/Only First Class/);
 const a=s.submit(ask({bn:'9',from:'020A',request:'7D'}),lake);assert.equal(a.to,'7D');assert.equal(s.submit(ask({bn:'10',from:'2L',request:'1A'}),lake).to,'1A');assert.equal(s.submit(ask({bn:'11',from:'74A',request:'32A'}),lake).to,'32A');
 assert.equal(s.decide({id:a.id,action:'offer',seat:'2A'},fc).offer,'2A','Flight Control can offer another cabin');
});
test('Seat Request: Flight Control opens and closes seats of one flight',()=>{
 const s=fixture(),set=body=>new Set(s.setSeats({flight:'MU586',date:DATE,...body},fc).open);
 assert.equal(set({seats:['1A','40A'],open:true}).size,34);assert.equal(s.submit(ask({request:'40A'}),lake).to,'40A');
 assert.equal(set({seats:['61A'],open:false}).has('61A'),false);assert.equal(set({action:'close-all'}).size,0);assert.equal(set({action:'reset'}).size,32);
 assert.throws(()=>set({seats:['99A'],open:true}),status(400));assert.throws(()=>set({seats:['1A'],open:1}),status(400));
 for(const flight of ['MU9586','MU578','MU9578'])assert.equal(s.seats(flight,DATE).open.length,32);
});
test('one request can ask for several seats of a row (31DFGH)',()=>{
 const s=fixture(),open=()=>s.seats('MU586',DATE).open,all=['31D','31F','31G','31H'];
 const a=s.submit(ask({request:'31hgfd'}),lake);assert.equal(a.to,'31DFGH');assert.deepEqual(s.seats('MU586',DATE).requested.map(item=>item.seat),all);
 assert.throws(()=>s.submit(ask({bn:'20',request:'31F'}),amy),status(409,/Seat 31F is already requested/));assert.throws(()=>s.submit(ask({bn:'20',request:'32ABD'}),amy),status(409,/Seat 32D is closed/));
 assert.throws(()=>s.submit(ask({bn:'20',request:'31DX'}),amy),status(400,/31X does not exist/));assert.throws(()=>s.submit(ask({bn:'20',request:'31D 32A'}),amy),status(400,/Enter a seat number/));
 const b=s.submit(ask({bn:'20',request:'32AB'}),amy);assert.throws(()=>s.decide({id:b.id,action:'offer',seat:'31GH'},fc),status(409,/also waiting for seat 31G/));
 assert.throws(()=>s.decide({id:a.id,action:'approve',seat:'31DF'},fc),status(409,/Offer them first/));assert.equal(s.decide({id:a.id,action:'approve'},fc).seat,'31DFGH');
 assert.ok(!all.some(seat=>open().includes(seat)));assert.deepEqual(all.map(seat=>s.control('MU586',DATE).given[seat]),Array(4).fill('012'));assert.throws(()=>s.decide({id:b.id,action:'offer',seat:'31H'},fc),status(409,/given to BN 012/));
 s.setSeats({flight:'MU586',date:DATE,action:'reset'},fc);assert.ok(!open().includes('31G'),'given seats stay closed');
 const offer=s.decide({id:b.id,action:'offer',seat:'61ba'},fc);assert.equal(offer.offer,'61AB');assert.equal(s.seats('MU586',DATE).requested.length,4);assert.equal(s.answer(b.id,{accept:true,offerId:offer.offerId},amy).seat,'61AB');assert.ok(!open().includes('61A')&&!open().includes('61B')&&open().includes('32A'));
});
test('Seat Request: crew, broken and red X seats cannot be asked for or given',()=>{
 const s=fixture(),set=body=>s.setSeats({flight:'MU586',date:DATE,...body},fc),a=s.submit(ask(),lake);
 const map=set({seats:['61A','44D'],mark:'crew'});assert.deepEqual(map.marks,{'61A':'crew','44D':'crew'});assert.equal(map.open.includes('61A'),false);
 assert.deepEqual(set({seats:['44D'],mark:'broken'}).marks,{'61A':'crew','44D':'broken'},'one mark for a seat');set({seats:['62A'],mark:'blocked'});
 assert.throws(()=>s.submit(ask({bn:'9',request:'61A'}),amy),status(409,/closed/));
 for(const [seat,text] of [['62A',/has a red X/],['44D',/is broken/],['61A',/is a crew seat/]])assert.throws(()=>s.decide({id:a.id,action:'offer',seat},fc),status(409,text));
 assert.throws(()=>set({seats:['62A'],open:true}),status(409,/Remove the mark/));assert.throws(()=>set({seats:['61F'],mark:'lock'}),status(409,/requested/));
 assert.throws(()=>set({seats:['61B'],mark:'x'}),status(400));assert.throws(()=>set({seats:['99A'],mark:'crew'}),status(400));
 const again=set({action:'reset'});assert.equal(again.marks['61A'],'crew');assert.equal(again.open.length,31,'reset keeps the marks');
 const free=set({seats:['61A','61B'],mark:''});assert.deepEqual([free.marks['61A'],free.open.includes('61A'),free.open.includes('61B')],[undefined,true,true],'without the mark the seat is as it was before');assert.deepEqual(free.unlocked,['61A','61B'],'an eTerm lock does not come back');assert.deepEqual(set({seats:['61B'],mark:'lock'}).unlocked,['61A']);set({seats:['61B'],mark:''});set({seats:['61B'],open:true});
 s.decide({id:a.id,action:'offer',seat:'63A'},fc);assert.throws(()=>set({seats:['63A'],mark:'lock'}),status(409));
 s.decide({id:a.id,action:'withdraw'},fc);s.decide({id:a.id,action:'approve'},fc);assert.throws(()=>set({seats:['61F'],mark:'crew'}),status(409,/already given/));
 assert.deepEqual(s.control('MU578',DATE).marks,{},'each flight has its own');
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
 assert.equal((await call('/seat-control/decide',control,{id:saved.id,action:'approve',seat:'61G'})).status,409);
 const offered=(await call('/seat-control/decide',control,{id:saved.id,action:'offer',seat:'61G'})).data;
 await new Promise(r=>setTimeout(r,20));await push.flush();
 assert.equal((await call('/seat-requests/'+saved.id+'/offer',user,{accept:true,offerId:offered.offerId})).data.status,'approved');
 const seen=(await call('/seat-control'+q,control)).data;assert.equal(seen.rows.length,0);assert.equal((await call('/seat-control/count',control)).data.count,0);
 const other=(await call('/seat-requests',user,ask({date,bn:'30',request:'61K'}))).data;await call('/seat-control/decide',control,{id:other.id,action:'approve'});
 await new Promise(r=>setTimeout(r,20));await push.flush();
 assert.deepEqual(sent.map(s=>[s.token,s.payload.title,s.payload.body,s.payload.url]),[['lake','Seat Request · BN 012','Flight Control offers seat 61G.','/app-seat.html'],['lake','Seat Request · BN 030','Seat 61K is approved.','/app-seat.html']]);
 const report=(await call('/seat-request-report?from='+date+'&to='+date,control)).data;assert.ok(report.rows.every(row=>row.closedBy==='Control'));assert.ok('fc' in report.photos);
});
