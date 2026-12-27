'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),Database=require('better-sqlite3');
const {FlightDayStore}=require('../flightDayStore');const {BoardingSqliteLive}=require('../boardingSqliteLive');
const log=fs.readFileSync(require('node:path').join(__dirname,'fixtures/boarding-box-bnd-ranges.log'),'utf8');
function setup(t){const db=new Database(':memory:');t.after(()=>db.close());db.exec(fs.readFileSync(require.resolve('../db'),'utf8').match(/db\.exec\(`([\s\S]*?)`\);/)[1]);let clock=Date.parse('2026-10-19T23:00:00Z');const now=()=>clock;const boarding=new BoardingSqliteLive({db,now});const store=new FlightDayStore({db,now,beforeAccess:()=>boarding.cleanupIfDue()});return {db,store,boarding,setClock:v=>{clock=Date.parse(v);}};}
test('SY/BND persist beside BAB, isolate dates, ignore PNR and older workstation snapshots',t=>{const {db,store}=setup(t);store.ingest(log+'\n2026 October 19, Monday, 15:37:00\n>PR\n PR: MU586/19OCT26\n SECRET/PNR');const row=store.snapshot().flights[0];assert.equal(row.gate,'156');assert.equal(row.bdt,'1145');assert.equal(row.ed,'1230');assert.equal(db.prepare('SELECT count(*) AS n FROM flight_day_sections').get().n,2);assert(!store.log().includes('SECRET/PNR'));store.ingest(log.replace(/15:36/g,'15:35').replace('GTD/156','GTD/999'));assert.equal(store.get('MU586').gate,'156');assert.equal(store.get('MU586','18OCT26'),null);const reopened=new FlightDayStore({db,now:()=>Date.parse('2026-10-19T23:00:00Z')});assert.equal(reopened.get('MU586').gate,'156');});
test('BAB cleanup atomically deletes SY and BND at next 07:00 Los Angeles boundary',t=>{const {db,store,setClock}=setup(t);store.ingest(log);setClock('2026-10-20T13:59:59Z');store.snapshot();assert.equal(db.prepare('SELECT count(*) AS n FROM flight_day_sections').get().n,2);setClock('2026-10-20T14:00:00Z');store.snapshot();assert.equal(db.prepare('SELECT count(*) AS n FROM flight_day_sections').get().n,0);store.ingest(log);assert.equal(db.prepare('SELECT count(*) AS n FROM flight_day_sections').get().n,0);});
test('BOX can load exclusively from committed SY/BND SQLite sections',async t=>{const {store,db}=setup(t);store.ingest(log);const {BoardingBoxCache}=require('../boardingBoxCache');const box=new BoardingBoxCache({db,loadLog:()=>store.log(),now:()=>Date.parse('2026-10-19T23:00:00Z')});const value=await box.read('MU586','19OCT26');assert.equal(value.source,'BND');assert.equal(value.passengers,298);assert.equal(value.total,300);});
test('HTTP publisher requires employee/device proof bound to the exact body',async t=>{
 const {store}=setup(t),express=require('express'),crypto=require('node:crypto'),os=require('node:os'),path=require('node:path');
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-flight-ingest-'));t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));const pair=crypto.generateKeyPairSync('ed25519'),file=path.join(dir,'devices.json');fs.writeFileSync(file,JSON.stringify({approved:{publicKey:pair.publicKey.export({type:'spki',format:'pem'})}}));
 const protection=require('../desktopProtection'),app=express();app.use(express.json({limit:'1100kb',verify:protection.captureBody}));app.use(protection.createApiGuard({devicesFile:file,authenticate:async req=>{if(req.get('Authorization')!=='Bearer employee')throw Error('no login');return {email:'staff@example.com'};}}));let updates=0;require('../flightDayStore').register(app,{store,onUpdate:()=>{updates++;}});const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>{server.closeAllConnections();server.close();});const url='http://127.0.0.1:'+server.address().port+'/flight-day-sync',body=JSON.stringify({log});
 const sign=()=>{const time=String(Date.now()),nonce=crypto.randomBytes(24).toString('base64url'),authorization='Bearer employee';return {'Content-Type':'application/json',Authorization:authorization,'X-MUFC-Device':'approved','X-MUFC-Time':time,'X-MUFC-Nonce':nonce,'X-MUFC-Signature':crypto.sign(null,Buffer.from(protection.message({method:'POST',url:'/flight-day-sync',time,nonce,authorization,body})),pair.privateKey).toString('base64url')};};
 assert.equal((await fetch(url,{method:'POST',body,headers:{'Content-Type':'application/json',Authorization:'Bearer employee'}})).status,403);assert.equal(updates,0);
 assert.equal((await fetch(url,{method:'POST',body:JSON.stringify({log:log+'tampered'}),headers:sign()})).status,403);assert.equal(updates,0);
 const response=await fetch(url,{method:'POST',body,headers:sign()});assert.equal(response.status,200);assert.equal((await response.json()).flights[0].gate,'156');assert.equal(updates,1);
});
test('the 07:00 cleanup keeps today\'s flights and removes yesterday\'s',t=>{
 const {db,store,boarding,setClock}=setup(t);store.ingest(log);
 const {DashboardSySnapshot}=require('../dashboardSySnapshot'),saved=new DashboardSySnapshot({db});
 saved.put({flightNo:'MU586',flightDate:'19OCT26',gate:'156'});
 setClock('2026-10-20T13:30:00Z');
 store.ingest(log.replaceAll('19OCT26','20OCT26').replace(/October 19, Monday/g,'October 20, Tuesday').replace(/15:36/g,'06:20'));
 saved.put({flightNo:'MU586',flightDate:'20OCT26',gate:'157'});
 const before=store.snapshot();assert.deepEqual(before.flights.map(row=>row.flightNo),['MU586']);
 setClock('2026-10-20T14:00:00Z');
 assert.deepEqual(store.snapshot(),before);
 assert.deepEqual(db.prepare('SELECT DISTINCT flight_date FROM flight_day_sections').all(),[{flight_date:'20OCT26'}]);
 assert.equal(saved.get('MU586','19OCT26'),null);assert.equal(saved.get('MU586','20OCT26').gate,'157');
 assert.equal(boarding.cleanupIfDue(),false);
});
