const test=require('node:test'),assert=require('node:assert/strict'),crypto=require('node:crypto'),express=require('express'),Database=require('better-sqlite3');
const {registerStaffSchedule}=require('../has/server/staffSchedule'),{createEmployeeStore}=require('../has/server/employees');
const DATE='2026-11-06',add=require('../has/public/schedule-summary').addDays,BACK=add(DATE,1);
const C={code:'C',color:'#99ff00'},F={code:'F',color:'#9999ff'},D={code:'D',color:'#ffff00'},X={code:'X',color:'#ffffff'},redX={code:'X',color:'#ff0000',remark:'Call Off / Sick'};
async function fixture(t,prepare=()=>{}){
 const db=new Database(':memory:');prepare(db);db.exec('CREATE TABLE employee_avatars(employee_id TEXT PRIMARY KEY,data TEXT)');
 const rows=[['one','Alice','Agent'],['two','Bob','Agent'],['three','Charlie','Agent'],['sup','Sue','Supervisor']].map(([id,nickname,position],i)=>({id,name:id+' full name',nickname,eid:String(1000+i),position,station:'LAX',account:'MU',loginId:''}));
 const employees={...createEmployeeStore(db,{seed:rows}),db},app=express();app.use(express.json());
 const service=registerStaffSchedule(app,{now:()=>new Date('2026-10-29T18:00:00Z'),employees,profiles:{linked:u=>employees.get().employees.find(e=>e.id===u.uid)},authenticate:async req=>({uid:req.headers.authorization})}),server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));
 t.after(()=>{service.close();server.closeAllConnections();server.close();db.close();});
 const request=async(user,path='',body)=>{const response=await fetch('http://127.0.0.1:'+server.address().port+'/staff-schedule-api/requests'+path,{method:body?'POST':'GET',headers:{authorization:user,'content-type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});return {status:response.status,data:await response.json()};};
 const seed=(date,assignments)=>db.prepare('INSERT OR REPLACE INTO staff_schedule_days VALUES(?,0,?)').run(date,JSON.stringify({assignments,budget:61}));
 const submit=(user,extra={})=>request(user,'',{requestId:crypto.randomUUID(),type:'shift_change',mode:'give',date:DATE,partnerId:'two',...extra});
 const options=(user,query)=>request(user,'/shift-options?'+new URLSearchParams(query));
 return {db,employees,request,seed,submit,options,day:date=>service.read(date).assignments};
}
test('Give Away: the colleague accepts, a manager approves, and only then the two cells change places',async t=>{
 const f=await fixture(t);
 for(const [i,rest] of [X,null].entries()){
  const date=add(DATE,i*7);f.seed(date,{one:C,three:F,...(rest?{two:rest}:{})});const before=f.day(date),r=(await f.submit('one',{date})).data;
  assert.equal(r.status,'awaiting_partner');assert.equal((await f.request('sup','/'+r.id,{action:'approve'})).status,403);assert.equal((await f.request('one','/'+r.id,{action:'confirm'})).status,403);assert.equal((await f.request('three','/'+r.id,{action:'confirm'})).status,404);
  assert.equal((await f.request('two')).data.requests.find(x=>x.id===r.id).canConfirm,true);
  assert.equal((await f.request('two','/'+r.id,{action:'confirm'})).data.status,'awaiting_supervisor');assert.deepEqual(f.day(date),before);assert.equal((await f.request('two','/'+r.id,{action:'approve'})).status,403);
  const done=(await f.request('sup','/'+r.id,{action:'approve'})).data;assert.equal(done.status,'approved');assert.equal(done.completedByName,'Sue');assert.deepEqual(f.day(date),{three:F,two:C,...(rest?{one:rest}:{})});
  assert.equal((await f.request('sup','/'+r.id,{action:'approve'})).status,409);
 }
 assert.deepEqual((await f.request('two')).data.notifications.map(n=>n.action),['approved','approved']);
});
test('a colleague who works, is on leave or called off cannot take a shift',async t=>{
 const f=await fixture(t),no=async(two,reason)=>{f.seed(DATE,{one:C,...(two?{two}:{})});const pick=(await f.options('one',{mode:'give',date:DATE})).data.employees.find(p=>p.id==='two');assert.equal(pick.eligible,!reason);assert.match(pick.reason,reason||/^$/);if(reason){const sent=await f.submit('one');assert.equal(sent.status,400);assert.match(sent.data.error,reason);}};
 await no(X);await no(null);await no(F,/already works F/);for(const leave of [redX,{code:'X',color:'#ffffff',approvedOff:true},{code:'VAC',color:'#fff2cc'},{code:'CS',color:'#000000'}])await no(leave,/on leave/);
 f.seed(DATE,{one:X,two:X});assert.match((await f.submit('one')).data.error,/no working shift/);
});
test('Swap Shifts exchanges both dates, and duties where both work that day',async t=>{
 const f=await fixture(t);
 for(const [first,second,after] of [[{one:F,two:X},{one:X,two:C},[{one:X,two:F},{one:C,two:X}]],[{one:F,two:C},{one:F,two:C},[{one:C,two:F},{one:C,two:F}]]]){
  f.seed(DATE,first);f.seed(BACK,second);const r=(await f.submit('one',{mode:'swap',returnDate:BACK})).data;assert.equal(r.status,'awaiting_partner');
  await f.request('two','/'+r.id,{action:'confirm'});assert.equal((await f.request('sup','/'+r.id,{action:'approve'})).data.status,'approved');assert.deepEqual([f.day(DATE),f.day(BACK)],after);
 }
 f.seed(DATE,{one:F,two:C});const same=(await f.submit('one',{mode:'swap',returnDate:DATE})).data;await f.request('two','/'+same.id,{action:'confirm'});await f.request('sup','/'+same.id,{action:'approve'});assert.deepEqual(f.day(DATE),{one:C,two:F});
 f.seed(DATE,{one:F,two:X});f.seed(BACK,{one:redX,two:C});assert.match((await f.submit('one',{mode:'swap',returnDate:BACK})).data.error,/Alice is on leave/);f.seed(BACK,{one:C,two:C});assert.match((await f.submit('one',{mode:'swap',returnDate:BACK})).data.error,/Both already work C/);f.seed(BACK,{});assert.match((await f.submit('one',{mode:'swap',returnDate:BACK})).data.error,/Bob has no working shift/);
});
test('a manager confirms directly for any two employees; an employee cannot',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:F,two:X});f.seed(BACK,{two:C});const body={mode:'swap',returnDate:BACK,confirm:true,employeeId:'one'};
 assert.equal((await f.submit('two',{...body,partnerId:'one',employeeId:'two'})).status,403);assert.equal((await f.submit('three',{employeeId:'one'})).status,403);assert.equal((await f.options('three',{mode:'give',date:DATE,employeeId:'one'})).status,403);
 const requestId=crypto.randomUUID(),r=await f.submit('sup',{...body,requestId});assert.equal(r.data.status,'approved');assert.deepEqual([f.day(DATE),f.day(BACK)],[{one:X,two:F},{one:C}]);
 assert.equal((await f.submit('sup',{...body,requestId})).data.id,r.data.id,'a retry does not apply twice');assert.deepEqual(f.day(DATE),{one:X,two:F});
 for(const id of ['one','two'])assert.equal((await f.request(id)).data.unread,1);assert.equal((await f.request('sup')).data.unread,0);
});
test('seven working days are refused, six are only pointed out, and a week already full is not made worse',async t=>{
 const f=await fixture(t),week=(id,n)=>{for(let i=1;i<=n;i++)f.seed(add(DATE,i),{[id]:D});};
 f.seed(DATE,{one:C});week('two',6);assert.match((await f.submit('one')).data.error,/Bob would work seven days/);assert.match((await f.submit('sup',{confirm:true,employeeId:'one'})).data.error,/seven days/);
 f.seed(add(DATE,6),{});const r=(await f.submit('one')).data;assert.match(r.warnings.join(),/Bob would work 6 days/);assert.doesNotMatch(r.warnings.join(),/hours/);assert.match((await f.request('sup')).data.requests[0].warnings.join(),/Bob would work \d+ hours/);
 for(let i=0;i<7;i++)f.seed(add(DATE,7+i),{one:i?C:F,...(i?{}:{two:C})});assert.equal((await f.submit('sup',{confirm:true,employeeId:'one',mode:'swap',date:add(DATE,7),returnDate:add(DATE,7)})).data.status,'approved');
});
test('a schedule edited meanwhile stops the change; decline and cancel leave the schedule alone',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C});let r=(await f.submit('one')).data;assert.equal((await f.submit('one')).status,409);f.seed(DATE,{one:D});assert.equal((await f.request('two','/'+r.id,{action:'confirm'})).status,409);assert.equal((await f.request('one','/'+r.id,{action:'cancel'})).data.status,'cancelled');
 r=(await f.submit('one')).data;assert.equal((await f.request('two','/'+r.id,{action:'decline',reason:'Busy'})).data.status,'declined');
 r=(await f.submit('one')).data;await f.request('two','/'+r.id,{action:'confirm'});f.seed(DATE,{one:D,two:F});assert.equal((await f.request('sup','/'+r.id,{action:'approve'})).status,409);assert.deepEqual(f.day(DATE),{one:D,two:F});
});
test('the options list the colleague’s days with the reason one cannot be taken',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:F});f.seed(BACK,{two:C});f.seed(add(DATE,2),{one:redX,two:C});
 const {data}=await f.options('one',{mode:'swap',date:DATE,partnerId:'two'});assert.deepEqual(data.assignment,F);assert.deepEqual(data.days.map(d=>[d.date,d.eligible]),[[BACK,true],[add(DATE,2),false]]);assert.match(data.days[1].reason,/Alice is on leave/);
});
test('the colleague is pushed first, then the manager',async t=>{
 const {createPushService}=require('../has/server/approvalPush'),{createNotificationCenter}=require('../has/server/notificationCenter');let push;const sent=[];
 const f=await fixture(t,db=>{db.exec('CREATE TABLE employee_accounts(uid TEXT PRIMARY KEY,employee_id TEXT NOT NULL,provider TEXT NOT NULL,created_at TEXT NOT NULL)');push=createPushService({db,env:{},send:async(token,payload)=>sent.push([token,payload.title,payload.body])});});t.after(()=>push.close());
 for(const uid of ['one','two','three','sup']){f.db.prepare("INSERT INTO employee_accounts VALUES(?,?,'password','now')").run(uid,uid);f.db.prepare("INSERT INTO notification_tokens VALUES(?,?,?,?,'ios-app','','now','now',1)").run(uid,uid,uid,uid);}
 const center=createNotificationCenter({db:f.db,employees:f.employees,profiles:{linked:u=>f.employees.get().employees.find(e=>e.id===u.uid)},push});t.after(()=>center.close?.());
 f.db.prepare('INSERT INTO hr_notification_policies VALUES(?,1,?)').run(JSON.stringify(['company','','']),JSON.stringify({schedule_approval:{enabled:true,positions:['Supervisor']}}));
 f.seed(DATE,{one:C});f.seed(BACK,{two:F});const wait=async()=>{await new Promise(resolve=>setTimeout(resolve,30));await push.flush();};
 const r=(await f.submit('one',{mode:'swap',returnDate:BACK})).data;await wait();assert.deepEqual(sent,[['two','Shift Change Request','Alice wants to swap shifts with you: C on '+DATE+' for your F on '+BACK+'. Open it to accept or decline.']]);
 await f.request('two','/'+r.id,{action:'confirm'});await wait();assert.deepEqual(sent.slice(1),[['sup','Approval Required','Alice submitted a Shift Change for '+DATE+'.']]);
});
