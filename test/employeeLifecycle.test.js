const test=require('node:test'),assert=require('node:assert/strict'),Database=require('better-sqlite3'),express=require('express');
const {createEmployeeStore,registerEmployees}=require('../has/server/employees'),{createProfileStore}=require('../has/server/employeeProfiles');
async function fixture(t){
 const db=new Database(':memory:'),store=createEmployeeStore(db,{seed:[['owner','Manager','MU'],['sup','Supervisor','MU'],['agent','Agent','MU'],['other','Agent','EK']].map(([id,position,account])=>({id,name:id+' person',station:'LAX',account,position,loginId:id==='owner'?'lake@mu.com':id==='other'?'':id+'@example.test',attach:true,detach:true,spotter:true}))}),profiles=createProfileStore(store),calls=[];let fail=false,users=[{uid:'email-only',email:'agent@example.test'},{uid:'first',email:'first@example.test'},{uid:'second',email:'second@example.test'}];
 for(const uid of ['first','second'])db.prepare('INSERT INTO employee_accounts VALUES(?,?,?,?)').run(uid,'agent','password','now');
 const directory={list:async()=>users,setDisabled:async()=>{},get:async uid=>users.find(user=>user.uid===uid)||null,
  create:async({email,password})=>{calls.push({create:email,password});if(fail)throw Object.assign(Error('x'),{response:{data:{error:{message:'EMAIL_EXISTS'}}}});const uid='new-'+users.length;users=[...users,{uid,email}];return uid;},
  update:async(uid,{email,password,removeProviders})=>{calls.push({update:uid,email,password,removeProviders});if(fail)throw Error('Firebase unavailable');users=users.map(user=>user.uid===uid?{...user,...(email?{email}:{})}:user);},
  remove:async uid=>{calls.push({remove:uid});if(fail)throw Error('Firebase unavailable');users=users.filter(user=>user.uid!==uid);}};
 const app=express();app.use(express.json());registerEmployees(app,{store,profiles,firebaseDirectory:directory,authenticate:async req=>{const uid=req.headers['x-user'];if(!uid)throw Error('Sign in');return {uid,email:uid==='owner'?'lake@mu.com':uid+'@example.test'};}});
 const server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));t.after(()=>{server.closeAllConnections();server.close();db.close();});
 const request=async(user,path,body)=>{const response=await fetch('http://127.0.0.1:'+server.address().port+'/employee-admin-api/organization'+path,{headers:{'x-user':user,'Content-Type':'application/json'},...(body?{method:'POST',body:JSON.stringify(body)}:{})});return {status:response.status,data:await response.json()};};
 return {db,store,calls,request,setUsers:value=>users=value,setFail:value=>fail=value};
}
test('account lookup lists linked and email-matched Firebase sign-ins',async t=>{
 const f=await fixture(t),result=await f.request('owner','/account?id=agent');
 assert.equal(result.status,200);assert.deepEqual(result.data.accounts.map(user=>user.uid).sort(),['email-only','first','second']);
 assert.equal((await f.request('agent','/account?id=sup')).status,403);
 assert.equal((await f.request('sup','/account?id=agent')).status,403); // a Supervisor cannot either
});
test('delete needs the typed name, then removes Firebase sign-ins and the employee',async t=>{
 const f=await fixture(t),revision=f.store.get().revision;
 const wrong=await f.request('owner','/delete',{id:'agent',revision,confirmName:'someone else'});
 assert.equal(wrong.status,400);assert.equal(f.calls.length,0);assert(f.store.get().employees.some(row=>row.id==='agent'));
 assert.equal((await f.request('sup','/delete',{id:'agent',revision,confirmName:'agent person'})).status,403);assert.equal(f.calls.length,0);
 const result=await f.request('owner','/delete',{id:'agent',revision,confirmName:'AGENT person'});
 assert.equal(result.status,200,JSON.stringify(result.data));assert.deepEqual(f.calls.map(call=>call.remove).sort(),['email-only','first','second']);
 assert.equal(f.store.get().employees.some(row=>row.id==='agent'),false);assert.equal(result.data.employees.some(row=>row.id==='agent'),false);
 assert.equal(f.db.prepare("SELECT count(*) n FROM employee_accounts WHERE employee_id='agent'").get().n,0);
 assert.equal(JSON.parse(f.db.prepare('SELECT snapshot FROM employee_deletions').get().snapshot).employees[0].id,'agent');
});
test('a failed Firebase delete keeps the employee for a retry',async t=>{
 const f=await fixture(t);f.setFail(true);
 const result=await f.request('owner','/delete',{id:'agent',revision:f.store.get().revision,confirmName:'agent person'});
 assert.equal(result.status,502);assert(f.store.get().employees.some(row=>row.id==='agent'));
});
test('create account makes a Firebase sign-in and links it once',async t=>{
 const f=await fixture(t);
 assert.equal((await f.request('owner','/create-account',{id:'other',email:'other@example.test',password:'short'})).status,400);
 const result=await f.request('owner','/create-account',{id:'other',email:'Other@Example.test',password:'Temp-pass-123'});
 assert.equal(result.status,200,JSON.stringify(result.data));assert.equal(result.data.email,'other@example.test');
 assert.equal(f.db.prepare("SELECT employee_id FROM employee_accounts WHERE uid=?").get(result.data.uid).employee_id,'other');
 assert.equal((await f.request('owner','/create-account',{id:'other',email:'again@example.test',password:'Temp-pass-123'})).status,409);
 assert.equal((await f.request('owner','/create-account',{id:'owner',email:'x@example.test',password:'Temp-pass-123'})).status,403);
 assert.equal((await f.request('sup','/create-account',{id:'agent',email:'y@example.test',password:'Temp-pass-123'})).status,403);
});
test('change account updates the email and password and keeps the profile linked',async t=>{
 const f=await fixture(t);f.setUsers([{uid:'email-only',email:'agent@example.test',providers:['password']},{uid:'google',email:'other@gmail.test',providers:['google.com']}]);
 f.db.prepare('INSERT INTO employee_accounts VALUES(?,?,?,?)').run('google','other','google.com','now');
 const change=(user,body)=>f.request(user,'/update-account',body),login=()=>f.store.get().employees.find(row=>row.id==='agent').loginId;
 assert.equal((await change('sup',{id:'agent',uid:'email-only',email:'x@example.test'})).status,403);
 assert.equal((await change('owner',{id:'agent',uid:'google',email:'x@example.test'})).status,409); // someone else's sign-in
 assert.equal((await change('owner',{id:'agent',uid:'email-only',email:'agent@example.test'})).status,400); // nothing to change
 assert.equal((await change('owner',{id:'agent',uid:'email-only',email:'sup@example.test'})).status,409);
 assert.equal((await change('owner',{id:'agent',uid:'email-only',email:'lake@mu.com'})).status,403);
 assert.equal((await change('owner',{id:'agent',uid:'email-only',email:'x@example.test',password:'short'})).status,400);
 assert.equal((await change('owner',{id:'other',uid:'google',email:'x@example.test'})).status,400); // a Google login needs a password
 assert.equal(f.calls.length,0);
 f.setFail(true);assert.equal((await change('owner',{id:'agent',uid:'email-only',email:'new@example.test'})).status,502);assert.equal(login(),'agent@example.test');f.setFail(false);
 const revision=f.store.get().revision,result=await change('owner',{id:'agent',uid:'email-only',email:'New@Example.test'});
 assert.equal(result.status,200,JSON.stringify(result.data));assert.equal(result.data.previousRevision,revision);assert.equal(result.data.revision,f.store.get().revision);
 assert.equal(login(),'new@example.test');assert.equal(f.db.prepare("SELECT employee_id FROM employee_accounts WHERE uid='email-only'").get().employee_id,'agent');
 assert.deepEqual((await f.request('owner','/account?id=agent')).data.accounts.map(user=>user.email),['new@example.test']);
 assert.equal((await change('owner',{id:'agent',uid:'email-only',email:'new@example.test',password:'New-pass-123'})).data.passwordChanged,true);
 assert.equal((await change('owner',{id:'other',uid:'google',email:'plain@example.test',password:'New-pass-123'})).status,200);
 assert.deepEqual(f.calls.at(-1).removeProviders,['google.com']);assert.equal(f.db.prepare("SELECT provider FROM employee_accounts WHERE uid='google'").get().provider,'password');
 assert.equal(JSON.stringify(f.db.prepare('SELECT * FROM employee_account_change_audit').all()).includes('New-pass'),false);
});
test('the Firebase list does not keep or share a list that started before a change',async()=>{
 const {createFirebaseDirectory}=require('../has/server/firebaseDirectory');let users=[],release,hold=true;const sent=[];
 const directory=createFirebaseDirectory({client:{request:async({url,data})=>{if(url.endsWith(':batchGet')){const seen=users;if(hold){hold=false;await new Promise(resolve=>release=resolve);}return {data:{users:seen}};}sent.push({url,data});users=[{localId:'a',email:'a@example.test'}];return {data:{localId:'a'}};}}});
 const early=directory.list();await new Promise(setImmediate);await directory.create({email:'a@example.test',password:'x'});
 assert.equal((await directory.list(true)).length,1);release();assert.equal((await early).length,0);assert.equal((await directory.list()).length,1);
 await directory.update('a',{email:'b@example.test',removeProviders:['google.com']});const body=sent.at(-1).data;
 assert.equal(body.localId,'a');assert.equal(body.email,'b@example.test');assert.equal('password' in body,false);assert.deepEqual(body.deleteProvider,['google.com']);assert(Number(body.validSince)>0);
});
test('the People page keeps sign-in accounts, which have no station, out of the LAX / MU filter',async()=>{
 const source=require('node:fs').readFileSync(require('node:path').join(__dirname,'../has/public/hr.js'),'utf8'),start=source.indexOf('const SITE_ACCOUNT='),end=source.indexOf('function updateAdditionalOptions');assert(start>0&&end>start);
 const accounts=[{uid:'a',email:'a@example.test'},{station:'LAX',account:'MU'},{station:'LAX',account:'CZ'}];
 const api=new Function('user','window','fetch',source.slice(start,end)+';return api;')({getIdToken:async()=>'t'},{},async()=>({ok:true,json:async()=>({accounts})}));
 assert.equal((await api({method:'GET'},'/account?id=x')).accounts.length,3);
 assert.deepEqual((await api({method:'GET'})).accounts,[{station:'LAX',account:'MU'}]);
});
