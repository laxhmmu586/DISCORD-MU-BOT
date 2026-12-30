const test=require('node:test'),assert=require('node:assert/strict'),crypto=require('node:crypto'),express=require('express'),Database=require('better-sqlite3');
const {registerStaffSchedule}=require('../has/server/staffSchedule'),{createEmployeeStore}=require('../has/server/employees'),{applyAttendanceToSchedule}=require('../has/server/scheduleRequests');
const DATE='2026-11-06',add=require('../has/public/schedule-summary').addDays;
async function fixture(t,prepare=()=>{}){
 const db=new Database(':memory:');prepare(db);db.exec('CREATE TABLE employee_avatars(employee_id TEXT PRIMARY KEY,data TEXT)');
 const rows=[['one','Alice','Agent'],['two','Bob','Agent'],['three','Charlie','Agent'],['sup','Sue','Supervisor'],['test','Test','Agent'],['other','Outside','Agent']].map(([id,name,position],i)=>({id,name:id+' full name',nickname:name,eid:String(1000+i),position,station:'LAX',account:id==='other'?'CZ':'MU',loginId:id==='test'?'test@hm.com':''}));
 const employees={...createEmployeeStore(db,{seed:rows}),db},app=express();app.use(express.json());const service=registerStaffSchedule(app,{now:()=>new Date('2026-10-29T18:00:00Z'),employees,profiles:{linked:u=>employees.get().employees.find(e=>e.id===u.uid)},authenticate:async req=>{if(!req.headers.authorization)throw Error('Sign in');return {uid:req.headers.authorization};}}),server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));t.after(()=>{service.close();server.closeAllConnections();server.close();db.close();});
 const request=async(user,path='',body)=>{const response=await fetch('http://127.0.0.1:'+server.address().port+'/staff-schedule-api'+path,{method:body?'POST':'GET',headers:{authorization:user,'content-type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});return {status:response.status,data:await response.json()};};
 const seed=(date,assignments)=>db.prepare('INSERT OR REPLACE INTO staff_schedule_days VALUES(?,0,?)').run(date,JSON.stringify({assignments,budget:61,dateColor:'#aabbcc',labels:['Holiday']}));
 const configure=async(id,keys,secondaryHours=0)=>{const config=(await request('sup','/requests/settings?period='+DATE)).data;return request('sup','/requests/settings',{revision:config.revision,employeeId:id,period:DATE,capabilities:keys||config.shifts.map(s=>s.key),secondaryHours,shiftHours:{'K|#ffff00':8,'TK|#dddddd':8}});};
 const submit=(user,type='off',extra={})=>request(user,'/requests',{requestId:crypto.randomUUID(),type,date:DATE,note:'Private note',...(type==='off'?{days:{[extra.date||DATE]:'X'}}:{}),...extra});
 // A record from before Trade Shift was removed.
 const oldTrade=(extra={})=>{const r={id:crypto.randomUUID(),employeeId:'one',partnerId:'two',type:'trade',date:DATE,note:'Private note',status:'approved',before:C,partnerBefore:F,revision:0,createdAt:'2026-10-28T18:00:00Z',updatedAt:'2026-10-28T18:00:00Z',...extra};db.prepare('INSERT INTO schedule_requests VALUES(?,?,?)').run(r.id,crypto.randomUUID(),JSON.stringify(r));return r;};
 await configure('one');await configure('two');return {db,oldTrade,employees,request,seed,configure,submit,read:service.read,base:'http://127.0.0.1:'+server.address().port};
}
const C={code:'C',color:'#99ff00'},F={code:'F',color:'#9999ff'},D={code:'D',color:'#ffff00'},X={code:'X',color:'#ffffff'},redA={code:'A',color:'#ff0000'};

test('completed requests expose the approving name to authorized viewers and retain the name snapshot',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C});const request=(await f.submit('one','off')).data;
 const approved=(await f.request('sup','/requests/'+request.id,{action:'approve',days:{[DATE]:'X'}})).data;
 assert.equal(approved.completedByName,'Sue');assert.equal(approved.automaticApproval,false);
 const saved=JSON.parse(f.db.prepare('SELECT data FROM schedule_requests WHERE id=?').get(request.id).data);assert.equal(saved.completedByName,'Sue');
 assert.equal((await f.request('one','/requests')).data.requests[0].completedByName,'Sue');assert.equal((await f.request('three','/requests')).data.requests.length,0);
});
test('historical approvals and denials resolve their reviewer from employee IDs and audit records',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C});const approved=(await f.submit('one','timesheet',{category:'report_time'})).data;await f.request('sup','/requests/'+approved.id,{action:'approve'});
 const denied=(await f.submit('one','timesheet',{category:'request_fix_time'})).data;await f.request('sup','/requests/'+denied.id,{action:'decline',reason:'Unable to accommodate this request'});
 for(const id of [approved.id,denied.id]){const r=JSON.parse(f.db.prepare('SELECT data FROM schedule_requests WHERE id=?').get(id).data);delete r.completedByName;delete r.approvalMode;if(id===denied.id){delete r.completedBy;delete r.completedAt;}f.db.prepare('UPDATE schedule_requests SET data=? WHERE id=?').run(JSON.stringify(r),id);}
 const requests=(await f.request('one','/requests')).data.requests;for(const r of requests){assert.equal(r.completedBy,'sup');assert.equal(r.completedByName,'Sue');assert(r.completedAt);}
});
test('request visibility is limited to requester, addressed trade partner, and Supervisor+; pending is private',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const r=f.oldTrade({status:'awaiting_partner'});
 for(const user of ['one','two','sup']){const list=(await f.request(user,'/requests')).data;assert.equal(list.pending,1);assert(list.requests.some(item=>item.id===r.id));}
 const outsider=(await f.request('three','/requests')).data;assert.equal(outsider.pending,0);assert.equal(outsider.requests.length,0);assert.equal((await f.request('three','/requests/'+r.id,{action:'confirm'})).status,404);
 assert.equal((await f.request('one','/requests/settings')).status,403);assert.equal((await f.request('other','/requests')).status,403);
 const preview=(await f.request('sup','/requests?view=self')).data;assert.equal(preview.canManage,false);assert.equal(preview.requests.length,0);
});
test('Request Off needs approval and renders an approved red X without altering other dates or employees',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const r=(await f.submit('one','off')).data;assert.equal((await f.request('two','/requests/'+r.id,{action:'approve'})).status,404);assert.equal((await f.request('sup','/requests/'+r.id,{action:'approve',days:{[DATE]:'X'}})).data.status,'approved');assert.equal(f.read(DATE).assignments.one.approvedOff,true);assert.equal(f.read(DATE).assignments.one.code,'X');assert.deepEqual(f.read(DATE).assignments.two,F);
});
test('I Can Work requires a supervisor-selected shift; approval cannot create seven working days',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:X});const r=(await f.submit('one','work')).data;assert.equal((await f.request('sup','/requests/'+r.id,{action:'approve'})).status,400);await f.configure('one',[]);
 for(let i=1;i<=6;i++)f.seed(add(DATE,i),{one:F});assert.equal((await f.request('sup','/requests/'+r.id,{action:'approve',shift:'F|#9999ff'})).status,400);f.seed(add(DATE,6),{one:X});assert.equal((await f.request('sup','/requests/'+r.id,{action:'approve',shift:'F|#9999ff'})).data.status,'approved');
});
test('submission retries are idempotent, dates are enforced, and declines do not change shifts',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const body={requestId:crypto.randomUUID(),type:'off',date:DATE,note:'',days:{[DATE]:'X'}};const first=await f.request('one','/requests',body);assert.equal((await f.request('one','/requests',body)).data.id,first.data.id);assert.equal((await f.request('one','/requests',{...body,date:add(DATE,1)})).status,409);
 assert.equal((await f.request('sup','/requests/'+first.data.id,{action:'decline',reason:'Unable to accommodate this request'})).data.status,'declined');assert.deepEqual(f.read(DATE).assignments,{one:C,two:F});
});
test('Trade Shift is refused, and requests made before it was removed stay readable but can only be closed',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});
 const refused=await f.submit('one','trade',{partnerId:'two'});assert.equal(refused.status,410);assert.match(refused.data.error,/no longer available/);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM schedule_requests').get().n,0);
 const done=f.oldTrade(),open=f.oldTrade({status:'awaiting_partner'}),waiting=f.oldTrade({status:'awaiting_supervisor',confirmedAt:'2026-10-28T19:00:00Z'});
 const list=(await f.request('one','/requests')).data.requests;assert.deepEqual(list.map(r=>r.id).sort(),[done.id,open.id,waiting.id].sort());assert.equal(list.find(r=>r.id===done.id).partnerName,'Bob');
 assert.notEqual((await f.request('two','/requests/'+open.id,{action:'confirm'})).status,200);assert.notEqual((await f.request('sup','/requests/'+waiting.id,{action:'approve'})).status,200);assert.deepEqual(f.read(DATE).assignments,{one:C,two:F});
 assert.equal((await f.request('two','/requests/'+open.id,{action:'decline',reason:'No longer needed'})).data.status,'declined');assert.equal((await f.request('one','/requests/'+waiting.id,{action:'cancel'})).data.status,'cancelled');
});
test('settings protect against stale edits and require explicit finite weekly hours',async t=>{
 const f=await fixture(t),config=(await f.request('sup','/requests/settings?period='+DATE)).data,body={revision:config.revision,employeeId:'one',period:DATE,capabilities:[],secondaryHours:0};assert.equal((await f.request('one','/requests/settings',body)).status,403);assert.equal((await f.request('sup','/requests/settings',{...body,secondaryHours:-1})).status,400);assert.equal((await f.request('sup','/requests/settings',body)).status,200);assert.equal((await f.request('sup','/requests/settings',body)).status,409);
});
test('attendance Call Off / Sick updates only its employee/date, is idempotent, and late requests do not change shifts',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const record={type:'sick',date:DATE,employeeId:'one',reference:'REQ-EXAMPLE'};assert.equal(applyAttendanceToSchedule({...f,record}),true);assert.deepEqual(f.read(DATE).assignments.two,F);assert.equal(f.read(DATE).assignments.one.code,'X');assert.equal(f.read(DATE).assignments.one.color,'#ff0000');assert.equal(f.read(DATE).assignments.one.remark,'Call Off / Sick');const revision=f.read(DATE).revision;assert.equal(applyAttendanceToSchedule({...f,record}),false);assert.equal(f.read(DATE).revision,revision);assert.equal(applyAttendanceToSchedule({...f,record:{...record,type:'late',reference:'REQ-LATE'}}),false);
});
test('deleting date appearance clears color, labels and Short settings while preserving assignments',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const r=await f.request('sup','',{date:DATE,revision:0,dateColor:null,labels:[],shortRoles:[]});assert.equal(r.status,200);assert.equal(r.data.dateColor,null);assert.deepEqual(r.data.labels,[]);assert.deepEqual(r.data.assignments,{one:C,two:F});
});


test('approve and deny create private persistent employee notifications with owner-only read receipts',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C});const off=(await f.submit('one','off')).data;await f.request('sup','/requests/'+off.id,{action:'approve',days:{[DATE]:'X'}});
 let inbox=(await f.request('one','/requests')).data;assert.equal(inbox.unread,1);assert.equal(inbox.notifications[0].action,'approved');assert.equal(f.read(DATE).assignments.one.color,'#ff0000');
 const notice=inbox.notifications[0];await f.request('three','/requests/notifications/read',{ids:[notice.id]});assert.equal((await f.request('one','/requests')).data.unread,1);
 await f.request('one','/requests/notifications/read',{ids:[notice.id]});assert.equal((await f.request('one','/requests')).data.unread,0);
 const work=(await f.submit('one','work')).data;await f.request('sup','/requests/'+work.id,{action:'decline',reason:'Unable to accommodate this request'});inbox=(await f.request('one','/requests')).data;assert.equal(inbox.unread,1);assert.equal(inbox.notifications[0].action,'declined');assert.equal((await f.request('three','/requests')).data.notifications.length,0);
});


test('I Can Work is limited to X or no assignment, including server-side enforcement for sick/vacation/call-off',async t=>{
 const f=await fixture(t);for(const code of ['C','VAC','CS','CO','N']){f.seed(DATE,{one:{code,color:'#ffffff'}});const r=await f.submit('one','work');assert.equal(r.status,400);assert.match(r.data.error,/only for Rest/);}
 f.seed(DATE,{});assert.equal((await f.submit('one','work')).status,200);
});


test('team visibility excludes out-of-account legacy assignments and uses real Q work hours, not its zero budget weight',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,other:{code:'D',color:'#ffff00',remark:'Private outside-account note'}});
 const context=(await f.request('one','?schema=2&start='+DATE)).data;assert.equal(context.days[0].assignments.other,undefined);assert(!JSON.stringify(context).includes('Private outside-account note'));
 const config=(await f.request('sup','/requests/settings?period='+DATE)).data;assert.equal(config.shifts.find(s=>s.code==='Q').hours,4);
});


test('live schedule stream invalidates schedule and private request changes without exposing payloads, and revokes removed accounts',{timeout:10000},async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const controller=new AbortController();t.after(()=>controller.abort());
 const response=await fetch(f.base+'/staff-schedule-api/stream',{headers:{authorization:'one'},signal:controller.signal});assert.equal(response.status,200);assert.match(response.headers.get('content-type'),/text\/event-stream/);const reader=response.body.getReader(),decoder=new TextDecoder();let buffer='';
 const revision=async()=>{for(;;){const boundary=buffer.indexOf('\n\n');if(boundary>=0){const frame=buffer.slice(0,boundary);buffer=buffer.slice(boundary+2);if(frame.startsWith('event: revision')){assert(!frame.includes('Private note'));return JSON.parse(frame.split('data: ')[1]).revision;}continue;}const chunk=await reader.read();assert.equal(chunk.done,false);buffer+=decoder.decode(chunk.value);}};
 const first=await revision();const result=await f.request('sup','',{date:DATE,revision:0,employeeId:'two',code:'D',color:'#ffff00'});assert.equal(result.status,200);const second=await revision();assert.notEqual(first,second);
 await f.submit('one','off');assert.notEqual(await revision(),second);
 const data=JSON.parse(f.db.prepare('SELECT data FROM pbb_employees').get().data);data.employees.find(e=>e.id==='one').account='CZ';f.db.prepare('UPDATE pbb_employees SET data=?').run(JSON.stringify(data));let ended=false;while(!ended)ended=(await reader.read()).done;assert(ended);
 assert.equal((await fetch(f.base+'/staff-schedule-api/stream')).status,401);
});


test('legacy color-specific skills merge into per-duty skills without changing weekly hours, and skill-only saves need no week',async t=>{
 const f=await fixture(t),legacy={people:{one:{capabilities:['A|#4f6200','A|#ff0000','C|#00ff00'],secondaryHours:{[DATE]:12}}},hours:{'F|#9999ff':6,'F|#6699ee':8}};
 f.db.prepare('UPDATE schedule_request_settings SET data=? WHERE id=1').run(JSON.stringify(legacy));
 const {roles,colors}=require('../has/server/staffSchedule');require('../has/server/scheduleRequests').createScheduleRequests({db:f.db,employees:f.employees,roster:()=>f.employees.get().employees,read:f.read,put:()=>{},roles,colors,today:()=>DATE});
 let config=(await f.request('sup','/requests/settings?period='+DATE)).data;assert.deepEqual(config.people.one.capabilities,['A','C']);assert.equal(config.people.one.secondaryHours[DATE],12);assert.equal(config.hours.F,8);
 const saved=await f.request('sup','/requests/settings',{revision:config.revision,employeeId:'one',capabilities:['F','B']});assert.equal(saved.status,200);config=saved.data;assert.deepEqual(config.people.one.capabilities,['F','B']);assert.equal(config.people.one.secondaryHours[DATE],12);
 assert.equal((await f.request('one','/requests/settings',{revision:config.revision,employeeId:'one',capabilities:['F']})).status,403);
});


test('request inbox retains two years of resolved results while preserving pending requests and audit data',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const r=(await f.submit('one','off')).data;await f.request('sup','/requests/'+r.id,{action:'decline',reason:'Unable to accommodate this request'});
 const old=JSON.parse(f.db.prepare('SELECT data FROM schedule_requests WHERE id=?').get(r.id).data);old.updatedAt='2024-10-29T17:59:59Z';old.completedAt=old.updatedAt;f.db.prepare('UPDATE schedule_requests SET data=? WHERE id=?').run(JSON.stringify(old),r.id);f.db.prepare('UPDATE schedule_request_notifications SET at=? WHERE request_id=?').run('2024-10-29T17:59:59Z',r.id);
 const pending=(await f.submit('one','off')).data;const data=JSON.parse(f.db.prepare('SELECT data FROM schedule_requests WHERE id=?').get(pending.id).data);data.createdAt='2024-10-29T17:59:59Z';f.db.prepare('UPDATE schedule_requests SET data=? WHERE id=?').run(JSON.stringify(data),pending.id);
 const list=(await f.request('one','/requests')).data;assert(!list.requests.some(row=>row.id===r.id));assert(list.requests.some(row=>row.id===pending.id));assert.equal(list.unread,0);assert(f.db.prepare('SELECT 1 FROM schedule_requests WHERE id=?').get(r.id));
});
test('recurring second-account total needs no week, is supervisor-only and counts in every future period',async t=>{
 const f=await fixture(t),initial=(await f.request('sup','/requests/settings')).data;
 const body={revision:initial.revision,employeeId:'one',secondaryWeeklyHours:36};
 assert.equal((await f.request('one','/requests/settings',body)).status,403);
 for(const value of [-1,169,'8',null])assert.equal((await f.request('sup','/requests/settings',{...body,secondaryWeeklyHours:value})).status,400);
 const saved=await f.request('sup','/requests/settings',body);assert.equal(saved.status,200);assert.equal(saved.data.people.one.secondaryWeeklyHours,36);assert.deepEqual(saved.data.people.one.capabilities,initial.people.one.capabilities);
 assert.equal((await f.request('sup','/requests/settings',body)).status,409);
 for(const date of [DATE,add(DATE,7)]){for(let d=1;d<5;d++)f.seed(add(date,d),{one:D});f.seed(date,{one:X});const r=await f.submit('one','work',{date});assert.equal(r.status,200);const approved=await f.request('sup','/requests/'+r.data.id,{action:'approve',shift:'C|#99ff00'});assert.equal(approved.data.status,'approved');const audit=f.db.prepare("SELECT data FROM schedule_request_audit WHERE request_id=? AND action='applied'").get(r.data.id);assert.equal(JSON.parse(audit.data).evaluation.weeks[0].secondAccountHours,36);}
 const config=(await f.request('sup','/requests/settings')).data;const zero=await f.request('sup','/requests/settings',{revision:config.revision,employeeId:'one',secondaryWeeklyHours:0});assert.equal(zero.status,200);assert.equal(zero.data.people.one.secondaryWeeklyHours,0);
});

test('picker and request catalogs use the dominant saved duty color without rewriting custom cells',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:{code:'C',color:'#00ff00'},two:{code:'C',color:'#00ff00'},three:C});f.seed(add(DATE,1),{one:{code:'A',color:'#274e13'},two:{code:'A',color:'#274e13'},three:redA});
 const data=(await f.request('sup','?start='+DATE+'&schema=2')).data,config=(await f.request('sup','/requests/settings')).data;
 assert.equal(data.colors.C,'#00ff00');assert.equal(data.colors.A,'#274e13');assert.equal(config.shifts.find(s=>s.code==='C').color,data.colors.C);assert.equal(config.shifts.find(s=>s.code==='A').color,data.colors.A);assert.equal(data.colors.CS,'#000000');assert.equal(f.read(DATE).assignments.three.color,C.color);assert.equal(f.read(add(DATE,1)).assignments.three.color,redA.color);
});

test('revision checks share the initial snapshot token, stay unchanged when idle and require schedule access',async t=>{
 const f=await fixture(t);
 f.seed(DATE,{one:C,two:F});const snapshot=(await f.request('one')).data;
 const check=()=>f.request('one','/revision');
 const first=await check();assert.equal(first.status,200);assert.deepEqual(first.data,{revision:snapshot.liveRevision});
 assert.deepEqual((await check()).data,first.data);
 assert.equal((await f.submit('one','off')).status,200);
 const next=await check();assert.notEqual(next.data.revision,first.data.revision);assert.deepEqual(Object.keys(next.data),['revision']);
 assert.deepEqual((await check()).data,next.data);
 assert.equal((await fetch(f.base+'/staff-schedule-api/revision')).status,401);
});


for(const category of ['report_time','forgot_punch','forgot_punch_meal','request_fix_time','cross_account_call_in'])test(category+' requires Supervisor approval, accepts past dates and preserves schedule duties',async t=>{
 const f=await fixture(t),date='2026-10-20';f.seed(date,{one:C});
 const body={requestId:crypto.randomUUID(),type:'timesheet',date,category,note:'Time correction details'};
 const first=await f.request('one','/requests',body);assert.equal(first.status,200);assert.equal(first.data.status,'awaiting_supervisor');assert.equal(first.data.category,category);assert.equal(first.data.canCancel,true);assert.equal(first.data.canApprove,false);
 assert.equal((await f.request('one','/requests',body)).data.id,first.data.id);
 assert.equal((await f.request('one','/requests',{...body,category:'invalid'})).status,409);
 assert.equal((await f.request('three','/requests')).data.requests.length,0);
 assert.equal((await f.request('three','/requests/'+first.data.id,{action:'approve'})).status,404);
 assert.equal((await f.request('one','/requests/'+first.data.id,{action:'approve'})).status,403);
 const manager=(await f.request('sup','/requests')).data;assert.equal(manager.requests[0].canApprove,true);assert.equal(manager.requests[0].canDecline,true);assert.equal(manager.pending,1);assert.equal(manager.unread,0);
 const approved=await f.request('sup','/requests/'+first.data.id,{action:'approve'});assert.equal(approved.status,200);assert.equal(approved.data.status,'approved');assert.equal(approved.data.completedBy,'sup');assert.deepEqual(f.read(date).assignments,{one:C});assert.equal(f.read(date).revision,0);
 assert.equal((await f.request('sup','/requests/'+first.data.id,{action:'approve'})).status,409);
 const result=(await f.request('one','/requests')).data;assert.equal(result.notifications[0].action,'approved');assert.equal(result.pending,0);
});

test('Report Time validation, denial and cancellation preserve unrelated schedule requests',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C});await f.submit('one','off');
 for(const extra of [{category:'invalid'},{note:'   '},{date:'2026-02-30'}])assert.equal((await f.submit('one','timesheet',{category:'report_time',...extra})).status,400);
 const result=await f.submit('one','timesheet',{category:'request_fix_time'});assert.equal(result.status,200);
 const denied=await f.request('sup','/requests/'+result.data.id,{action:'decline',reason:'Unable to accommodate this request'});assert.equal(denied.status,200);assert.equal(denied.data.status,'declined');assert.deepEqual(f.read(DATE).assignments,{one:C});
 assert.equal((await f.request('one','/requests')).data.notifications[0].action,'declined');
 const next=await f.submit('one','timesheet',{category:'report_time'});const cancelled=await f.request('one','/requests/'+next.data.id,{action:'cancel'});assert.equal(cancelled.status,200);assert.equal(cancelled.data.status,'cancelled');assert.equal((await f.request('sup','/requests/'+next.data.id,{action:'approve'})).status,409);
});

test('Report Time approval follows Supervisor rank even when Schedule editing is granted or revoked',async t=>{
 const f=await fixture(t),result=await f.submit('one','timesheet',{category:'report_time'});
 f.db.prepare('INSERT OR REPLACE INTO employee_permission_overrides VALUES(?,?)').run('three',JSON.stringify({'schedule.edit':true}));
 assert.equal((await f.request('three','/requests')).data.requests.length,0);assert.equal((await f.request('three','/requests/'+result.data.id,{action:'approve'})).status,404);
 f.db.prepare('INSERT OR REPLACE INTO employee_permission_overrides VALUES(?,?)').run('sup',JSON.stringify({'schedule.edit':false}));
 assert.equal((await f.request('sup','/requests')).data.requests[0].canApprove,true);assert.equal((await f.request('sup','/requests/'+result.data.id,{action:'approve'})).status,200);
});

test('historical notification-only Report Time records remain processed and read-only',async t=>{
 const f=await fixture(t),result=await f.submit('one','timesheet',{category:'report_time'});
 const row=f.db.prepare('SELECT data FROM schedule_requests WHERE id=?').get(result.data.id),r=JSON.parse(row.data);r.status='notified';r.completedAt=r.createdAt;f.db.prepare('UPDATE schedule_requests SET data=? WHERE id=?').run(JSON.stringify(r),r.id);
 const manager=(await f.request('sup','/requests')).data;assert.equal(manager.requests[0].status,'notified');assert.equal(manager.requests[0].canApprove,false);assert.equal(manager.pending,0);assert.equal((await f.request('sup','/requests/'+r.id,{action:'approve'})).status,409);
});

test('Request Off ranges keep applicant choices, require a second review and atomically apply mixed X/VAC days',async t=>{
 const f=await fixture(t),end=add(DATE,2),days={[DATE]:'X',[add(DATE,1)]:'VAC',[end]:'X'};f.seed(DATE,{one:C,two:F});f.seed(add(DATE,1),{one:D});
 const body={requestId:crypto.randomUUID(),type:'off',date:DATE,endDate:end,note:'Family trip; CTO on Saturday',days};
 const created=await f.request('one','/requests',body);assert.equal(created.status,200);assert.deepEqual(created.data.requestedDays,days);assert.equal(created.data.endDate,end);
 assert.equal((await f.request('one','/requests',body)).data.id,created.data.id);
 assert.equal((await f.request('one','/requests',{...body,days:{...days,[DATE]:'VAC'}})).status,409);
 assert.equal((await f.request('sup','/requests/'+created.data.id,{action:'approve'})).status,400);
 assert.equal((await f.request('sup','/requests/'+created.data.id,{action:'approve',days:{[DATE]:'X'}})).status,400);assert.deepEqual(f.read(DATE).assignments,{one:C,two:F});
 const result=await f.request('sup','/requests/'+created.data.id,{action:'approve',days});assert.equal(result.data.status,'approved');assert.deepEqual(result.data.approvedDays,days);
 for(const [date,code] of Object.entries(days)){assert.equal(f.read(date).assignments.one.code,code);assert.equal(f.read(date).assignments.one.approvedOff,true);}assert.deepEqual(f.read(DATE).assignments.two,F);
 assert.equal((await f.request('one','/requests')).data.notifications[0].endDate,end);
});
test('Request Off validates range choices, blocks overlaps, and rolls back every day when one snapshot is stale',async t=>{
 const f=await fixture(t),end=add(DATE,1),days={[DATE]:'X',[end]:'VAC'};f.seed(DATE,{one:C});f.seed(end,{one:D});
 for(const extra of [{days:{}},{days:{...days,[end]:'CTO'}},{endDate:add(DATE,-1)},{endDate:add(DATE,367)}])assert.equal((await f.submit('one','off',{endDate:end,days,...extra})).status,400);
 const r=(await f.submit('one','off',{endDate:end,days})).data;
 assert.equal((await f.submit('one','off',{date:end})).status,409);
 f.seed(end,{one:F});assert.equal((await f.request('sup','/requests/'+r.id,{action:'approve',days})).status,409);assert.deepEqual(f.read(DATE).assignments,{one:C});assert.deepEqual(f.read(end).assignments,{one:F});
 assert.equal((await f.request('one','/requests/'+r.id,{action:'cancel'})).data.status,'cancelled');assert.deepEqual(f.read(DATE).assignments,{one:C});
});
test('all Supervisors can review Request Off even without schedule editing; delegated Agents cannot approve it',async t=>{
 const f=await fixture(t);const current=f.employees.get();f.db.prepare('UPDATE pbb_employees SET data=?').run(JSON.stringify({...current,employees:current.employees.map(p=>p.id==='sup'?{...p,permissionOverrides:{'schedule.edit':false}}:p.id==='three'?{...p,permissionOverrides:{'schedule.edit':true}}:p)}));
 f.seed(DATE,{one:C});const r=(await f.submit('one','off')).data;
 assert.equal((await f.request('sup','/requests')).data.requests.find(p=>p.id===r.id).canApprove,true);
 assert([403,404].includes((await f.request('three','/requests/'+r.id,{action:'approve',days:{[DATE]:'X'}})).status));
 assert.equal((await f.request('sup','/requests/'+r.id,{action:'approve',days:{[DATE]:'VAC'}})).data.status,'approved');assert.equal(f.read(DATE).assignments.one.code,'VAC');
});

test('rejection requires a reason and preserves it privately with its audit record',async t=>{
 const f=await fixture(t);f.seed(DATE,{one:C,two:F});const r=f.oldTrade({status:'awaiting_partner'});
 for(const reason of [undefined,'','   ',42,'x'.repeat(1001)]){assert.equal((await f.request('two','/requests/'+r.id,{action:'decline',reason})).status,400);assert.equal((await f.request('one','/requests')).data.requests[0].status,'awaiting_partner');}
 assert.equal((await f.request('three','/requests/'+r.id,{action:'decline',reason:'Private'})).status,404);
 const result=await f.request('two','/requests/'+r.id,{action:'decline',reason:'  Cannot cover this shift  '});assert.equal(result.data.rejectionReason,'Cannot cover this shift');assert.deepEqual(f.read(DATE).assignments,{one:C,two:F});
 assert.equal((await f.request('one','/requests')).data.requests[0].rejectionReason,'Cannot cover this shift');const audit=f.db.prepare("SELECT data FROM schedule_request_audit WHERE request_id=? AND action='decline'").get(r.id);assert.equal(JSON.parse(audit.data).rejectionReason,'Cannot cover this shift');
 const manager=(await f.submit('one','timesheet',{category:'report_time'})).data;assert.equal((await f.request('sup','/requests/'+manager.id,{action:'decline'})).status,400);assert.equal((await f.request('sup','/requests/'+manager.id,{action:'decline',reason:'Incorrect time'})).data.rejectionReason,'Incorrect time');
});
test('two-year history includes its exact boundary and notifications, with pending history preserved',async t=>{
 const f=await fixture(t);const r=(await f.submit('one','timesheet',{category:'report_time'})).data;await f.request('sup','/requests/'+r.id,{action:'decline',reason:'Incorrect time'});
 for(const at of ['2026-10-20T00:00:00Z','2024-10-29T18:00:00Z']){const saved=JSON.parse(f.db.prepare('SELECT data FROM schedule_requests WHERE id=?').get(r.id).data);saved.completedAt=at;f.db.prepare('UPDATE schedule_requests SET data=? WHERE id=?').run(JSON.stringify(saved),r.id);f.db.prepare('UPDATE schedule_request_notifications SET at=? WHERE request_id=?').run(at,r.id);const inbox=(await f.request('one','/requests')).data;assert(inbox.requests.some(row=>row.id===r.id));assert(inbox.notifications.some(row=>row.requestId===r.id));}
});
