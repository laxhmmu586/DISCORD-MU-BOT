const test=require('node:test'),assert=require('node:assert/strict'),Database=require('better-sqlite3'),express=require('express');
const {createEmployeeStore,registerEmployees}=require('../has/server/employees'),{createProfileStore}=require('../has/server/employeeProfiles');
async function fixture(t){
 const db=new Database(':memory:'),store=createEmployeeStore(db,{seed:[['owner','Manager','MU'],['sup','Supervisor','MU'],['agent','Agent','MU'],['other','Agent','EK']].map(([id,position,account])=>({id,name:id+' person',station:'LAX',account,position,loginId:id==='owner'?'lake@mu.com':id==='other'?'':id+'@example.test',attach:true,detach:true,spotter:true}))}),profiles=createProfileStore(store),calls=[];let fail=false,users=[{uid:'email-only',email:'agent@example.test'},{uid:'first',email:'first@example.test'},{uid:'second',email:'second@example.test'}];
 for(const uid of ['first','second'])db.prepare('INSERT INTO employee_accounts VALUES(?,?,?,?)').run(uid,'agent','password','now');
 const directory={list:async()=>users,setDisabled:async()=>{},get:async uid=>users.find(user=>user.uid===uid)||null,
  create:async({email,password})=>{calls.push({create:email,password});if(fail)throw Object.assign(Error('x'),{response:{data:{error:{message:'EMAIL_EXISTS'}}}});const uid='new-'+users.length;users=[...users,{uid,email}];return uid;},
  remove:async uid=>{calls.push({remove:uid});if(fail)throw Error('Firebase unavailable');users=users.filter(user=>user.uid!==uid);}};
 const app=express();app.use(express.json());registerEmployees(app,{store,profiles,firebaseDirectory:directory,authenticate:async req=>{const uid=req.headers['x-user'];if(!uid)throw Error('Sign in');return {uid,email:uid==='owner'?'lake@mu.com':uid+'@example.test'};}});
 const server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));t.after(()=>{server.closeAllConnections();server.close();db.close();});
 const request=async(user,path,body)=>{const response=await fetch('http://127.0.0.1:'+server.address().port+'/employee-admin-api/organization'+path,{headers:{'x-user':user,'Content-Type':'application/json'},...(body?{method:'POST',body:JSON.stringify(body)}:{})});return {status:response.status,data:await response.json()};};
 return {db,store,calls,request,setFail:value=>fail=value};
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
