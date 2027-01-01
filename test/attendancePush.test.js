const test=require('node:test'),assert=require('node:assert/strict'),Database=require('better-sqlite3'),express=require('express'),crypto=require('node:crypto');
const {createEmployeeStore}=require('../has/server/employees'),{createProfileStore}=require('../has/server/employeeProfiles');
const {createPushService}=require('../has/server/approvalPush'),{createNotificationCenter}=require('../has/server/notificationCenter'),{registerAttendance}=require('../attendanceRequests');
async function fixture(t){
 const db=new Database(':memory:'),pbb=new Database(':memory:');db.exec('CREATE TABLE employee_avatars(employee_id TEXT PRIMARY KEY,data TEXT NOT NULL)');
 const seed=[['agent','Agent','LAX','MU'],['agent2','Agent','LAX','MU'],['lead','Lead','LAX','MU'],['lead2','Lead','LAX','MU'],['sup','Supervisor','LAX','MU'],['duty','Duty Manager','LAX','MU'],['business','Manager','LAX','MU'],['hq','HR Manager','HQ','HQ'],['czagent','Agent','LAX','CZ'],['czlead','Lead','LAX','CZ'],['sfolead','Lead','SFO','MU']].map(([id,position,station,account])=>({id,name:id,eid:id,position,station,account,loginId:id+'@example.test',attach:false,detach:false,spotter:false}));
 const employees={...createEmployeeStore(db,{seed}),db},profiles=createProfileStore(employees),users=seed.map(row=>({uid:row.id,email:row.loginId,provider:'password'}));users.forEach(user=>profiles.status(user));
 const sent=[],discord=[],push=createPushService({db,env:{},send:async(token,payload)=>sent.push({token,payload})});
 for(const {uid} of users)db.prepare('INSERT INTO notification_tokens VALUES(?,?,?,?,?,?,?,?,1)').run(uid,uid,crypto.randomUUID(),uid,'ios-app','','now','now');
 const center=createNotificationCenter({db,employees,profiles,push});
 const app=express();app.use(express.json());
 const service=registerAttendance(app,{employees,profiles,db:pbb,authenticate:async req=>users.find(u=>u.uid===req.headers.authorization),renderCards:async()=>[],client:{channels:{fetch:async()=>({send:async m=>{discord.push(m);}})}}});
 const server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));
 t.after(()=>{service.close();push.close();server.closeAllConnections();server.close();db.close();pbb.close();});
 const post=async(user,body)=>(await fetch('http://127.0.0.1:'+server.address().port+'/attendance-api/requests',{method:'POST',headers:{authorization:user,'Content-Type':'application/json'},body:JSON.stringify({requestId:crypto.randomUUID(),employeeId:user,type:'late',date:'2026-10-14',arrivalTime:'10:15',reason:'Private reason',...body})})).status;
 const settle=async()=>{await new Promise(resolve=>setTimeout(resolve,20));await push.flush();};
 return {db,push,center,sent,discord,post,settle,tokens:()=>sent.map(s=>s.token).sort()};
}
test('Coming Late reaches Lead and above of the same account, once, without the reason',async t=>{
 const f=await fixture(t),requestId=crypto.randomUUID();
 assert.equal(await f.post('agent',{requestId}),201);assert.equal(await f.post('agent',{requestId}),200);await f.settle();
 assert.deepEqual(f.tokens(),['business','duty','lead','lead2','sup']);
 const {payload}=f.sent[0];assert.equal(payload.title,'Coming Late');assert.equal(payload.body,'agent is coming late on Wed, Oct 14. Expected arrival: 10:15.');assert.equal(payload.url,'/schedule');
 assert.doesNotMatch(JSON.stringify(f.sent),/Private reason/);assert.equal(f.discord.length,1);
});
test('Call Off / Sick does the same, and a Lead is not told about their own request',async t=>{
 const f=await fixture(t);assert.equal(await f.post('lead',{type:'sick'}),201);await f.settle();
 assert.deepEqual(f.tokens(),['business','duty','lead2','sup']);
 assert.equal(f.sent[0].payload.title,'Call Off / Sick');assert.equal(f.sent[0].payload.body,'lead called off / sick for Wed, Oct 14.');
});
test('another account tells its own Leads only',async t=>{
 const f=await fixture(t);assert.equal(await f.post('czagent',{type:'sick'}),201);await f.settle();assert.deepEqual(f.tokens(),['czlead']);
});
test('HR can switch it off, and a push failure never blocks the request or Discord',async t=>{
 const f=await fixture(t);
 f.db.prepare('INSERT INTO hr_notification_policies VALUES(?,1,?)').run(JSON.stringify(['company','','']),JSON.stringify({attendance:{enabled:false,positions:[]}}));
 assert.equal(await f.post('agent',{}),201);await f.settle();assert.equal(f.sent.length,0);
 f.db.exec("CREATE TRIGGER reject_push BEFORE INSERT ON approval_push_outbox BEGIN SELECT RAISE(ABORT,'queue unavailable'); END;");
 assert.equal(await f.post('agent',{}),201);assert.equal(f.discord.length,2);
});
