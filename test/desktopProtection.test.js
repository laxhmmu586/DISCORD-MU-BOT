const test=require('node:test'),assert=require('node:assert/strict'),crypto=require('node:crypto'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const express=require('express');
const {createApiGuard,captureBody,staticGuard,message,privateApi,privatePage}=require('../desktopProtection');
const {withoutEid}=require('../employeeDataProtection');
test('private pages blocked before every static mount; Info removed',async t=>{
 const app=express();app.use(staticGuard);app.use((_q,r)=>r.send('public'));
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>server.close());const base='http://127.0.0.1:'+server.address().port;
 for(const route of ['/index.html','/public/index.html','/public/public/index.html','/has/index.html','/index','/report.html','/cbs.html'])assert.equal((await fetch(base+route)).status,403,route);
 for(const route of ['/info','/info.html','/has/info.html','/info/'])assert.equal((await fetch(base+route)).status,410,route);
 assert.equal((await fetch(base+'/flights.html')).status,200);assert.equal((await fetch(base+'/has-pbb.html')).status,200);assert(!privateApi('/has-pbb-api/context'));
});
test('device proof, employee login, request binding, replay and revocation',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-device-'));t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 const file=path.join(dir,'devices.json'),pair=crypto.generateKeyPairSync('ed25519');
 const devices={approved:{publicKey:pair.publicKey.export({type:'spki',format:'pem'})}};fs.writeFileSync(file,JSON.stringify(devices));
 const app=express();app.use(express.json({verify:captureBody}));app.use(createApiGuard({devicesFile:file,authenticate:async req=>{if(req.get('Authorization')!=='Bearer employee')throw Error('login');return {uid:'employee',email:'employee@mu.com'};}}));app.use((_q,r)=>r.json({ok:true}));
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>server.close());const base='http://127.0.0.1:'+server.address().port;
 const sign=(url='/search?q=SY',body='',method='GET',authorization='Bearer employee',time=String(Date.now()))=>{
  const nonce=crypto.randomBytes(24).toString('base64url');return {'Content-Type':'application/json',Authorization:authorization,'X-MUFC-Device':'approved','X-MUFC-Time':time,'X-MUFC-Nonce':nonce,'X-MUFC-Signature':crypto.sign(null,Buffer.from(message({method,url,time,nonce,authorization,body})),pair.privateKey).toString('base64url')};
 };
 for(const p of ['/search?q=SY','/cbs-cases','/psm-report','/sales-report/download','/desktop-access','/dashboard-snapshot']){
  assert.equal((await fetch(base+p,{headers:{Authorization:'Bearer employee',Origin:'https://www.mufcapp.net','User-Agent':'MUFC Desktop'}})).status,403,p);
 }
 assert.equal((await fetch(base+'/cbs-cases',{method:'POST'})).status,200,'passenger PIR submission is public');
 for(const route of ['/cbs-cases/from-baggage/MU123456','/cbs-cases/12/update']){
  assert.equal((await fetch(base+route,{method:'POST'})).status,403,route);
 }
 const headers=sign();assert.equal((await fetch(base+'/search?q=SY',{headers})).status,200);assert.equal((await fetch(base+'/search?q=SY',{headers})).status,403,'replay');
 assert.equal((await fetch(base+'/search?q=PD',{headers:sign()})).status,403,'path binding');
 assert.equal((await fetch(base+'/search?q=SY',{headers:{...sign(),Authorization:'Bearer stolen'}})).status,403,'token binding');
 assert.equal((await fetch(base+'/search?q=SY',{headers:sign('/search?q=SY','','GET','')})).status,403,'login needed even with device signature');
 assert.equal((await fetch(base+'/search?q=SY',{headers:sign('/search?q=SY','','GET','Bearer employee',String(Date.now()-120000))})).status,403,'expired');
 const url='/psm-report/remark',body='{"a":1}';assert.equal((await fetch(base+url,{method:'POST',body,headers:sign(url,body,'POST')})).status,200);
 assert.equal((await fetch(base+url,{method:'POST',body:'{"a":2}',headers:sign(url,body,'POST')})).status,403,'body binding');
 devices.approved.revoked=true;fs.writeFileSync(file,JSON.stringify(devices));assert.equal((await fetch(base+'/search?q=SY',{headers:sign()})).status,403,'revoked without restart');
 assert.equal((await fetch(base+'/staff-schedule-api')).status,200,'web workflow retained');
});
test('employees read Flight Control without an approved device; nothing else opens',async t=>{
 const app=express();app.use(express.json({verify:captureBody}));
 app.use(createApiGuard({devicesFile:path.join(os.tmpdir(),'no-such-devices.json'),isEmployee:user=>user.uid==='employee',authenticate:async req=>{const uid=String(req.get('Authorization')||'').replace('Bearer ','');if(!uid)throw Error('login');return {uid,email:uid+'@example.com'};}}));app.use((_q,r)=>r.json({ok:true}));
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>server.close());const base='http://127.0.0.1:'+server.address().port;
 const status=async(route,uid,method='GET')=>(await fetch(base+route,{method,headers:uid?{Authorization:'Bearer '+uid}:{}})).status;
 const reads=['/search?q=SY%20MU586&core=1','/dashboard-snapshot?flightNo=MU586','/flight-sy?flightNo=MU586','/sy-live-stream','/warning-acknowledgements?flightNo=MU586','/cbs-missing-bags'];
 for(const route of reads){
  assert.equal(await status(route,'employee'),200,route);
  assert.equal(await status(route,'stranger'),403,route+' for a sign-in without an employee record');
  assert.equal(await status(route),403,route+' without a sign-in');
 }
 for(const route of ['/search?q=PD','/search?q=SYLVIA','/search','/cbs-cases','/psm-report','/reports/version','/sales-report/download','/stored-report'])assert.equal(await status(route,'employee'),403,route);
 for(const route of ['/warning-acknowledgements','/nextday-info/send','/cbs-missing-bags','/dashboard-snapshot'])assert.equal(await status(route,'employee','POST'),403,'POST '+route);
});
test('employee information omits EID recursively',()=>{
 assert.deepEqual(withoutEid({employees:[{id:'a',eid:'123',name:'A'}],profile:{eid:'321',name:'B'}}),{employees:[{id:'a',name:'A'}],profile:{name:'B'}});
});

test('Baggage web operations require employee login without device proof; other operations stay desktop-only',async t=>{
 const app=express();let reached=0;
 app.use(express.json({verify:captureBody}));
 app.use(createApiGuard({devicesFile:path.join(os.tmpdir(),'unused-baggage-device-registry.json'),authenticate:async req=>{if(req.get('Authorization')!=='Bearer employee')throw Error('login');return {uid:'employee',email:'employee@mu.com'};}}));
 app.use((req,res)=>{reached++;res.json({ok:true,user:req.baggageUser.uid,body:req.body});});
 const server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));t.after(()=>{server.closeAllConnections();server.close();});const base='http://127.0.0.1:'+server.address().port;
 const operations=[['GET','/test-baggage/MU383736'],['GET','/test-baggage/B6123456'],['GET','/test-baggage/3U515289'],['POST','/test-baggage',{noTag:true,direction:'inbound',bagTag:'No Tag'}],['POST','/test-baggage/MU383736/update',{type:'location',location:'Office'}],['GET','/cbs-unresolved-baggage'],['POST','/cbs-unresolved-baggage/12/update',{action:'exchange',newTagNumber:'MU123456'}]];
 for(const [method,url,body] of operations){
  for(const authorization of ['', 'Bearer invalid']){const before=reached;const response=await fetch(base+url,{method,headers:{'Content-Type':'application/json',...(authorization?{Authorization:authorization}:{})},...(body?{body:JSON.stringify(body)}:{})});assert.equal(response.status,401,url);assert.equal(reached,before,'Unauthorized request must not reach storage');}
  const response=await fetch(base+url,{method,headers:{Authorization:'Bearer employee','Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});assert.equal(response.status,200,url);assert.match(response.headers.get('cache-control'),/no-store/);assert.equal((await response.json()).user,'employee');
 }
 for(const [method,url,body] of [['GET','/search?q=SY'],['GET','/test-baggage-report'],['GET','/cbs-cases'],['DELETE','/test-baggage/MU383736'],['POST','/cbs-unresolved-baggage/12/update',{action:'close'}],['POST','/cbs-unresolved-baggage/12/update',{action:'location'}],['POST','/cbs-unresolved-baggage/12/update',{}],['DELETE','/cbs-unresolved-baggage/12']]){
  const response=await fetch(base+url,{method,headers:{Authorization:'Bearer employee','Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});assert.equal(response.status,403,url);
 }
});
test('employee admin edits do not publish or erase legacy employee identifiers',async t=>{
 const Database=require('better-sqlite3'),db=new Database(':memory:');
 const {createEmployeeStore,registerEmployees}=require('../has/server/employees');
 const store=createEmployeeStore(db,{seed:[{id:'agent',name:'Agent',station:'LAX',account:'MU',eid:'12345',position:'Agent',attach:false,detach:false,spotter:false}]});
 const app=express();app.use(express.json());app.use(require('../employeeDataProtection').middleware);
 registerEmployees(app,{store,authenticate:async()=>({uid:'owner',email:'lake@mu.com'})});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>{server.close();db.close();});
 const url='http://127.0.0.1:'+server.address().port+'/employee-admin-api',response=await fetch(url);assert.equal(response.status,200);
 const view=await response.json();assert(!('eid' in view.employees[0]));view.employees[0].nickname='Updated';
 const saved=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(view)});assert.equal(saved.status,200);assert(!('eid' in (await saved.json()).employees[0]));assert.equal(store.get().employees[0].eid,'12345');
});
test('hosting excludes original page code and all desktop aliases',()=>{
 const {hosting}=require('../public/firebase.json');
 for(const name of ['index.html','report.html','report.js','cbs.html','info.html'])assert(hosting.ignore.includes('**/'+name));
 for(const source of ['/report.html','/info'])assert(hosting.rewrites.some(r=>r.source===source&&['/desktop-only.html','/removed.html'].includes(r.destination)));
 for(const source of ['/index.html','/has/index.html','/index','/public/index.html','/public/public/index.html','/cbs.html','/has/cbs.html','/cbs','/lbs'])assert(!hosting.rewrites.some(r=>r.source===source),'Retired page falls through to a real 404');
 assert(privateApi('/cbs-cases'));assert(!privateApi('/cbs-scan'));assert(!privatePage('/has-report'));
});

test('MUFC iPhone app self-enrolls with an employee login for LBS, Notes and Report; the rest still needs an administrator',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-iphone-'));t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 const file=path.join(dir,'devices.json'),admin=[...require('../has/server/employees').ADMIN_EMAILS][0];
 const users={'Bearer employee':{uid:'employee',email:'employee@mu.com'},'Bearer stranger':{uid:'stranger',email:'stranger@example.com'},'Bearer review':{uid:'employee',email:'test@hm.com'},'Bearer admin':{uid:'admin',email:admin}};
 const app=express();app.use(express.json({verify:captureBody}));app.use((req,_res,next)=>{req.reviewAccount=req.get('Authorization')==='Bearer review';next();});
 app.use(createApiGuard({devicesFile:file,isEmployee:user=>user.uid==='employee',authenticate:async req=>{const user=users[req.get('Authorization')];if(!user)throw Error('login');return user;}}));app.use((_q,r)=>r.json({ok:true}));
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>server.close());const base='http://127.0.0.1:'+server.address().port;
 const device=()=>{const pair=crypto.generateKeyPairSync('ed25519'),publicKey=pair.publicKey.export({type:'spki',format:'pem'});return {pair,publicKey,id:crypto.createHash('sha256').update(publicKey).digest('hex')};};
 const call=(d,url,authorization,body='',method=body?'POST':'GET')=>{const time=String(Date.now()),nonce=crypto.randomBytes(24).toString('base64url');
  return fetch(base+url,{method,...(body?{body}:{}),headers:{'Content-Type':'application/json',Authorization:authorization,'X-MUFC-Device':d.id,'X-MUFC-Time':time,'X-MUFC-Nonce':nonce,'X-MUFC-Signature':crypto.sign(null,Buffer.from(message({method,url,time,nonce,authorization,body})),d.pair.privateKey).toString('base64url')}});};
 const enroll=(d,authorization,computer)=>call(d,'/desktop-device-enroll',authorization,JSON.stringify({id:d.id,publicKey:d.publicKey,computer}));
 const phone=device();
 assert.equal((await call(phone,'/cbs-cases','Bearer employee')).status,403,'unknown iPhone');
 assert.equal((await enroll(phone,'Bearer employee','MUFC iPhone app')).status,200,'employee enrolls the iPhone app');
 assert.equal(JSON.parse(fs.readFileSync(file,'utf8'))[phone.id].scope,'lbs');
 for(const p of ['/cbs-cases','/cbs-revision','/cbs-unresolved-baggage/3','/test-baggage'])assert.equal((await call(phone,p,'Bearer employee')).status,200,p);
 const open=['/notes-book?view=app','/notes-book/image/a','/notes-broadcast?view=app','/reports/version','/vip-report?from=a','/inad-report','/sales-details-report','/reissue-report','/case-report','/seat-request-report','/sales-report/meta?flightNo=MU586','/sales-report/download?flightNo=MU586'];
 for(const p of open){
  assert.equal((await call(phone,p,'Bearer employee')).status,200,p);
  assert.equal((await call(phone,p,'Bearer stranger')).status,403,p+' for a sign-in without an employee record');
  assert.equal((await fetch(base+p,{headers:{Authorization:'Bearer employee'}})).status,403,p+' outside the app');
 }
 for(const p of ['/notes-book','/sales-report/download'])assert.equal((await call(phone,p,'Bearer review')).status,403,p+' for the review account');
 assert.equal((await call(phone,'/reissue-report/remark','Bearer employee','{}')).status,200);
 for(const p of ['/reissue-report/edit','/reissue-report/delete','/reissue-report/sync','/refuse-report/remark','/refuse-report/photos','/notes'])assert.equal((await call(phone,p,'Bearer employee','{}')).status,403,'POST '+p);
 for(const p of ['/psm-report','/refuse-report','/stored-report','/reports/x','/search?q=PD','/desktop-access']){
  const response=await call(phone,p,'Bearer employee');assert.equal(response.status,403,p);assert.equal((await response.json()).code,'DESKTOP_REQUIRED');
 }
 const computer=device();
 const refused=await enroll(computer,'Bearer employee','LAX-PC-7');assert.equal(refused.status,403,'computers still need an administrator');assert.equal((await refused.json()).code,'DESKTOP_ADMIN_REQUIRED');
 assert.equal((await enroll(phone,'Bearer admin','MUFC iPhone app')).status,200,'administrator approves the iPhone');
 assert.equal(JSON.parse(fs.readFileSync(file,'utf8'))[phone.id].scope,undefined);
 assert.equal((await call(phone,'/psm-report','Bearer employee')).status,200,'Report after administrator approval');
 const devices=JSON.parse(fs.readFileSync(file,'utf8'));devices[phone.id].revoked=true;fs.writeFileSync(file,JSON.stringify(devices));
 assert.equal((await call(phone,'/cbs-cases','Bearer employee')).status,403,'revoked');
 assert.equal((await enroll(phone,'Bearer employee','MUFC iPhone app')).status,403,'revoked iPhone cannot re-enroll');
});
