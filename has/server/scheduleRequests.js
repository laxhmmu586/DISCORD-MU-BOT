const crypto=require('node:crypto');
const summary=require('../public/schedule-summary');
const groups=require('../public/employee-account-groups');
const fail=(message,status=400)=>{throw Object.assign(Error(message),{status});};
const off=new Set(['X','VAC','N','CS','CO']);
const working=a=>Boolean(a&&!off.has(a.code));
// Resting that day: not scheduled (—) or an ordinary X. A red X is approved time off or Call Off.
const resting=a=>!a||(a.code==='X'&&!a.approvedOff&&String(a.color||'').toLowerCase()!=='#ff0000');
const shiftKey=a=>a?String(a.code):'';
const same=(a,b)=>JSON.stringify(a||null)===JSON.stringify(b||null);
function validDate(value){if(typeof value!=='string'||!/^20\d\d-\d\d-\d\d$/.test(value)||!Number.isFinite(Date.parse(value))||new Date(value).toISOString().slice(0,10)!==value)fail('Choose a valid date.');return value;}
function requestDates(start,end=start){validDate(start);validDate(end);if(end<start)fail('End date must be on or after the start date.');const dates=[];for(let d=start;d<=end;d=summary.addDays(d,1)){if(dates.length>=366)fail('Choose a range of at most 366 days.');dates.push(d);}return dates;}
function offChoices(dates,values){if(!values||Array.isArray(values)||typeof values!=='object'||Object.keys(values).length!==dates.length||dates.some(date=>!['X','VAC'].includes(values[date])))fail('Select X or Vacation for every requested date. Vacation uses CTO.');return Object.fromEntries(dates.map(date=>[date,values[date]]));}
function createScheduleRequests({db,employees,roster,read,put,roles,colors,getColors=()=>colors,today,now=()=>new Date()}){
 db.exec("CREATE TABLE IF NOT EXISTS schedule_requests(id TEXT PRIMARY KEY,request_key TEXT UNIQUE NOT NULL,data TEXT NOT NULL);CREATE TABLE IF NOT EXISTS schedule_request_settings(id INTEGER PRIMARY KEY CHECK(id=1),revision INTEGER NOT NULL,data TEXT NOT NULL);INSERT OR IGNORE INTO schedule_request_settings VALUES(1,0,'{}');CREATE TABLE IF NOT EXISTS schedule_request_audit(id INTEGER PRIMARY KEY,request_id TEXT,actor_id TEXT NOT NULL,action TEXT NOT NULL,data TEXT NOT NULL,at TEXT NOT NULL)");
 db.exec('CREATE TABLE IF NOT EXISTS schedule_request_notifications(id TEXT PRIMARY KEY,employee_id TEXT NOT NULL,request_id TEXT NOT NULL,action TEXT NOT NULL,at TEXT NOT NULL,seen_at TEXT)');
 const notify=(r,action,except=null)=>{for(const id of new Set([r.employeeId,...(r.partnerId?[r.partnerId]:[])]))if(id!==except)db.prepare('INSERT INTO schedule_request_notifications VALUES(?,?,?,?,?,NULL)').run(crypto.randomUUID(),id,r.id,action,now().toISOString());};
 // Collapse historical color-specific qualifications into one skill per duty.
 db.transaction(()=>{const row=db.prepare('SELECT * FROM schedule_request_settings WHERE id=1').get(),before=JSON.parse(row.data);if(before.version===2)return;const people={};for(const [id,p] of Object.entries(before.people||{}))people[id]={...p,capabilities:[...new Set((p.capabilities||[]).map(key=>String(key).split('|')[0]).filter(code=>Object.hasOwn(roles,code)&&!off.has(code)))]};const hours={};for(const [key,value] of Object.entries(before.hours||{})){const code=key.split('|')[0];if(Object.hasOwn(roles,code)&&typeof value==='number'&&Number.isFinite(value))hours[code]=Math.max(hours[code]??0,value);}const after={version:2,people,hours};db.prepare('UPDATE schedule_request_settings SET revision=revision+1,data=? WHERE id=1').run(JSON.stringify(after));db.prepare('INSERT INTO schedule_request_audit(actor_id,action,data,at) VALUES(?,?,?,?)').run('system','skill-migration',JSON.stringify({before,after}),now().toISOString());})();
 const settings=()=>{const r=db.prepare('SELECT * FROM schedule_request_settings WHERE id=1').get();return {revision:r.revision,people:{},hours:{},...JSON.parse(r.data)};};
 const catalog=()=>{const hours=settings().hours;return Object.entries(getColors()).filter(([code])=>!off.has(code)).map(([code,color])=>({key:code,code,color,label:roles[code],hours:Object.hasOwn(hours,code)?hours[code]:code==='Q'?4:summary.rows.find(row=>row.codes.includes(code))?.hours??null})).sort((a,b)=>a.code.localeCompare(b.code));};
 const person=id=>{const p=people().find(p=>p.id===id);if(!p)fail('Employee is not eligible for this schedule.',403);return p;};
 const audit=(r,actor,action,data)=>db.prepare('INSERT INTO schedule_request_audit(request_id,actor_id,action,data,at) VALUES(?,?,?,?,?)').run(r?.id||null,actor,action,JSON.stringify(data),now().toISOString());
 const save=r=>db.prepare('UPDATE schedule_requests SET data=? WHERE id=?').run(JSON.stringify(r),r.id);
 const get=id=>{const row=db.prepare('SELECT data FROM schedule_requests WHERE id=?').get(id);if(!row)fail('Request not found.',404);return JSON.parse(row.data);};
 function week(id,date,changes=[]){
  const start=summary.periodStart(date),p=person(id),config=settings().people[id]||{},catalogByKey=memo('catalog',()=>new Map(catalog().map(s=>[s.key,s])));let hours=0,days=0;const unknown=[];
  for(let i=0;i<7;i++){const d=summary.addDays(start,i),change=changes.find(c=>c.employeeId===id&&c.date===d),a=change?change.assignment:dayOf(d).assignments[id];if(working(a)){days++;const value=catalogByKey.get(shiftKey(a))?.hours;if(value==null)unknown.push('No working hours are set for '+a.code+'.');else hours+=value;}}
  const secondary=groups.memberships(p).some(a=>!groups.same(a,{station:'LAX',account:'MU'}));
  const external=config.secondaryWeeklyHours??config.secondaryHours?.[start];if(secondary&&external===undefined)unknown.push('No second-account hours are entered for '+(p.nickname||p.name)+'.');
  return {employeeId:id,start,end:summary.addDays(start,6),days,scheduleHours:hours,secondAccountHours:external||0,hours:hours+(external||0),unknown:[...new Set(unknown)]};
 }
 function validateChanges(changes){
  // Hours that nobody entered cannot be checked against 40, so a Supervisor decides.
  const weeks=[];for(const change of changes){person(change.employeeId);const result=week(change.employeeId,change.date,changes);if(result.days>=7)fail('A Friday–Thursday week cannot contain seven working days.');weeks.push(result);}
  return {weeks,needsApproval:weeks.some(w=>w.days>=6||w.hours>40||w.unknown.length)};
 }
 // Shift Change. Give Away: a colleague who rests that day takes the shift. Swap Shifts: each works the other's day.
 // On every date the two people exchange what they have, so two who both work that day exchange duties.
 const label=id=>{const p=people().find(p=>p.id===id);return p?.nickname||p?.name||'Employee';};
 const shortDay=date=>new Date(date+'T12:00:00Z').toLocaleDateString('en-US',{month:'short',day:'numeric',timeZone:'UTC'});
 const shiftDates=(date,returnDate)=>[...new Set([date,...(returnDate?[returnDate]:[])])];
 function shiftCells(id,partnerId,dates){return Object.fromEntries(dates.map(date=>{const day=dayOf(date).assignments;return [date,{own:day[id]||null,partner:day[partnerId]||null}];}));}
 function checkShiftDay(id,partnerId,date,cells,mode){
  const {own,partner}=cells[date];
  if(!working(own))fail(label(id)+' has no working shift on '+shortDay(date)+'.');
  if(!working(partner)&&!resting(partner))fail(label(partnerId)+' is on leave on '+shortDay(date)+'.');
  if(mode==='give'&&working(partner))fail(label(partnerId)+' already works '+partner.code+' on '+shortDay(date)+'.');
  if(working(partner)&&partner.code===own.code)fail('Both already work '+own.code+' on '+shortDay(date)+'.');
 }
 function shiftChanges({employeeId:id,partnerId,mode,date,returnDate},cells){
  checkShiftDay(id,partnerId,date,cells,mode);
  if(mode==='swap'){
   const back=cells[returnDate];if(!working(back.partner))fail(label(partnerId)+' has no working shift on '+shortDay(returnDate)+'.');
   if(!working(back.own)&&!resting(back.own))fail(label(id)+' is on leave on '+shortDay(returnDate)+'.');
   if(working(back.own)&&back.own.code===back.partner.code)fail('Both already work '+back.own.code+' on '+shortDay(returnDate)+'.');
  }
  const changes=Object.entries(cells).flatMap(([d,cell])=>[{employeeId:id,date:d,assignment:cell.partner},{employeeId:partnerId,date:d,assignment:cell.own}]),warnings=new Set();
  for(const c of changes){
   const before=week(c.employeeId,c.date),after=week(c.employeeId,c.date,changes),range=shortDay(after.start)+' – '+shortDay(after.end);
   if(after.days>=7&&after.days>before.days)fail(label(c.employeeId)+' would work seven days in the week '+range+'.');
   if(after.days>=6&&after.days>before.days)warnings.add(label(c.employeeId)+' would work '+after.days+' days in the week '+range+'.');
   if(after.hours>40&&after.hours>before.hours)warnings.add(label(c.employeeId)+' would work '+after.hours+' hours in the week '+range+'.');
  }
  return {changes,warnings:[...warnings]};
 }
 // Hours can include a second job: only managers see them.
 const shownWarnings=(list,access)=>(list||[]).filter(text=>access.canEdit||!/ hours in /.test(text));
 const shiftSubject=(body,access)=>{const id=body.employeeId||access.employeeId;if(typeof id!=='string')fail('Choose an employee.');if(id!==access.employeeId&&!access.canEdit)fail('You can only change your own shift.',403);person(id);return id;};
 function shiftMode(mode){if(!['give','swap'].includes(mode))fail('Choose Give Away or Swap Shifts.');return mode;}
 // Each step of the form: who can be chosen for a date, and then which of the colleague's days.
 function shiftOptions(query,access){const outer=scope;scope=outer||{};try{return listShiftOptions(query,access);}finally{scope=outer;}}
 function listShiftOptions(query,access){
  const mode=shiftMode(query.mode),id=shiftSubject(query,access),date=validDate(query.date);if(date<today())fail('Choose today or a future date.');
  const day=read(date).assignments,brief=a=>a?{code:a.code,color:a.color,...(a.displayLabel?{displayLabel:a.displayLabel}:{})}:null,attempt=fn=>{try{return {eligible:true,reason:'',warnings:shownWarnings(fn()?.warnings,access)};}catch(error){return {eligible:false,reason:error.message,warnings:[]};}};
  const employees=people().filter(p=>p.id!==id).map(p=>{const cells=shiftCells(id,p.id,[date]);return {id:p.id,name:p.nickname||p.name,assignment:brief(day[p.id]),...attempt(()=>mode==='give'?shiftChanges({employeeId:id,partnerId:p.id,mode,date},cells):checkShiftDay(id,p.id,date,cells,mode))};});
  const result={assignment:brief(day[id]),employees};
  if(mode==='swap'&&query.partnerId){
   const partnerId=String(query.partnerId);person(partnerId);if(partnerId===id)fail('Choose a different employee.');result.days=[];
   for(let i=0,d=today();i<62;i++,d=summary.addDays(d,1)){const cells=shiftCells(id,partnerId,shiftDates(date,d)),back=cells[d];if(!working(back.partner))continue;result.days.push({date:d,assignment:brief(back.partner),own:brief(back.own),...attempt(()=>shiftChanges({employeeId:id,partnerId,mode,date,returnDate:d},cells))});}
  }
  return result;
 }
 // What each of the two had when it was asked for; a later edit of the schedule makes the request stale.
 function shiftRequestChanges(r){
  person(r.employeeId);person(r.partnerId);const dates=shiftDates(r.date,r.returnDate),cells=shiftCells(r.employeeId,r.partnerId,dates);
  for(const d of dates)if(!same(cells[d].own,r.cells[d].own)||!same(cells[d].partner,r.cells[d].partner))fail('The schedule changed on '+shortDay(d)+'. Cancel this request and submit it again.',409);
  return shiftChanges(r,cells);
 }
 function changesFor(r,assignment){
  const day=read(r.date);if(!(r.type==='off'&&r.endDate)&&!same(day.assignments[r.employeeId],r.before))fail('This schedule changed. Cancel this request and submit it again.',409);
  if(r.type==='off'&&r.endDate){const choices=offChoices(requestDates(r.date,r.endDate),assignment);return requestDates(r.date,r.endDate).map(date=>{if(!same(read(date).assignments[r.employeeId],r.beforeByDate?.[date]))fail('This schedule changed on '+date+'. Cancel this request and submit it again.',409);return {employeeId:r.employeeId,date,assignment:{code:choices[date],color:choices[date]==='VAC'?'#fff2cc':'#ff0000',approvedOff:true}};});}
  if(r.type==='off'){const code=offChoices([r.date],assignment)[r.date];return [{employeeId:r.employeeId,date:r.date,assignment:{code,color:code==='VAC'?'#fff2cc':'#ff0000',approvedOff:true}}];}
  const shift=catalog().find(s=>s.key===String(assignment||'').split('|')[0]);if(!shift)fail('Choose a working shift for I Can Work.');return [{employeeId:r.employeeId,date:r.date,assignment:{code:shift.code,color:shift.color}}];
 }
 // While list() or shiftOptions() runs, schedule, employee and roster lookups reuse one parsed copy instead of reparsing per request.
 let scope=null;const memo=(key,fn)=>scope?(scope[key]??=fn()):fn();
 const dayOf=date=>memo('day '+date,()=>read(date)),people=()=>memo('roster',roster),allEmployees=()=>memo('all',()=>employees.getAll?.().employees||employees.get().employees),activeEmployees=()=>memo('active',()=>employees.get().employees);
 const actorName=id=>{const p=allEmployees().find(p=>p.id===id);return p?.nickname||p?.name||null;};
 function apply(r,actor,assignment,automatic=false){if(r.type==='timesheet'){r.status='approved';r.completedAt=now().toISOString();r.completedBy=actor;r.completedByName=actorName(actor);r.approvalMode=automatic?'automatic':'supervisor';save(r);audit(r,actor,'approved',r);notify(r,'approved');return r;}if(r.date<today()||r.returnDate&&r.returnDate<today())fail('Past schedule dates cannot be changed by a request.');const shift=r.type==='shift_change'?shiftRequestChanges(r):null,changes=shift?shift.changes:changesFor(r,assignment);const evaluation=shift?{warnings:shift.warnings}:r.type==='off'?{weeks:[],needsApproval:false}:validateChanges(changes);for(const date of new Set(changes.map(c=>c.date))){const day=read(date);for(const c of changes.filter(c=>c.date===date)){if(c.assignment)day.assignments[c.employeeId]=c.assignment;else delete day.assignments[c.employeeId];}day.revision++;put(day);}if(r.type==='off')r.approvedDays=assignment;r.status='approved';r.completedAt=now().toISOString();r.completedBy=actor;r.completedByName=actorName(actor);r.approvalMode=automatic?'automatic':'supervisor';audit(r,actor,'applied',{changes,evaluation});save(r);notify(r,'approved',r.direct?actor:null);return r;}
 const historyCutoff=()=>{const date=new Date(now()),year=date.getUTCFullYear()-2,month=date.getUTCMonth(),day=date.getUTCDate();date.setUTCDate(1);date.setUTCFullYear(year);date.setUTCMonth(month);date.setUTCDate(Math.min(day,new Date(Date.UTC(year,month+1,0)).getUTCDate()));return date;};
 const recent=r=>['awaiting_partner','awaiting_supervisor'].includes(r.status)||Date.parse(r.completedAt||r.updatedAt||r.createdAt)>=historyCutoff().getTime();
 const canReviewOff=access=>{const row=activeEmployees().find(p=>p.id===access.employeeId);return !!row&&(require('../public/employee-positions').canPublishReadSign(row.position)||require('./serverOwners').isOwner(row.loginId));};
 const isTimesheetNotice=r=>r.type==='timesheet'&&r.status==='notified';
 const noticeRecipient=id=>people().some(p=>p.id===id&&require('../public/employee-positions').canPublishReadSign(p.position));
 const canReview=(r,access)=>['off','timesheet'].includes(r.type)?canReviewOff(access):access.canEdit;
 const visible=(r,access)=>r.type==='timesheet'?r.employeeId===access.employeeId||canReviewOff(access):r.type==='off'&&canReviewOff(access)||access.canEdit||[r.employeeId,r.partnerId].includes(access.employeeId);
 function completion(r){
  if(!['approved','declined'].includes(r.status))return {};
  const legacy=!r.completedBy?db.prepare("SELECT actor_id,at FROM schedule_request_audit WHERE request_id=? AND action IN (?,?) ORDER BY id DESC LIMIT 1").get(r.id,r.status==='approved'?'approved':'decline',r.status==='approved'?'applied':'decline'):null;
  const id=r.completedBy||legacy?.actor_id||null;
  return {completedBy:id,completedByName:r.completedByName||actorName(id),completedAt:r.completedAt||legacy?.at||r.updatedAt||null,automaticApproval:r.status==='approved'&&(r.approvalMode==='automatic'||(!r.approvalMode&&r.type==='trade'&&id===r.partnerId&&r.confirmedBy===r.partnerId&&!r.approvalReasons?.length))};
 }
 function view(r,access){const p=people().find(p=>p.id===r.employeeId),partner=people().find(p=>p.id===r.partnerId);return {...r,...(r.warnings?{warnings:shownWarnings(r.warnings,access)}:{}),...completion(r),canReceiveNotification:isTimesheetNotice(r)&&r.status==='notified'&&noticeRecipient(access.employeeId),employeeName:p?.nickname||p?.name||'Employee',partnerName:partner?.nickname||partner?.name||'',canConfirm:r.type==='shift_change'&&r.status==='awaiting_partner'&&r.partnerId===access.employeeId,canApprove:r.status==='awaiting_supervisor'&&r.type!=='trade'&&canReview(r,access),canCancel:['awaiting_partner','awaiting_supervisor'].includes(r.status)&&r.employeeId===access.employeeId,canDecline:(r.status==='awaiting_partner'&&r.partnerId===access.employeeId)||(r.status==='awaiting_supervisor'&&canReview(r,access))};}
 function list(access){const outer=scope;scope=outer||{};try{const requests=db.prepare('SELECT data FROM schedule_requests ORDER BY rowid DESC').all().map(row=>JSON.parse(row.data)).filter(r=>visible(r,access)&&recent(r)).map(r=>view(r,access));const notifications=db.prepare('SELECT * FROM schedule_request_notifications WHERE employee_id=? AND at>=? ORDER BY at DESC,rowid DESC LIMIT 100').all(access.employeeId,new Date(historyCutoff().getTime()).toISOString()).map(n=>{const r=get(n.request_id);return {id:n.id,requestId:r.id,type:r.type,...(r.partnerId?{partnerName:people().find(p=>p.id===r.partnerId)?.nickname||people().find(p=>p.id===r.partnerId)?.name||''}:{}),category:r.category,employeeName:people().find(p=>p.id===r.employeeId)?.nickname||people().find(p=>p.id===r.employeeId)?.name||'Employee',date:r.date,endDate:r.endDate,action:n.action,at:n.at,seenAt:n.seen_at};});return {employeeId:access.employeeId,canManage:access.canEdit,requests,notifications,unread:notifications.filter(n=>!n.seenAt).length,pending:requests.filter(r=>['awaiting_partner','awaiting_supervisor'].includes(r.status)).length};}finally{scope=outer;}}
 const spans=r=>[[r.date,r.endDate||r.date],...(r.returnDate?[[r.returnDate,r.returnDate]]:[])],overlaps=(a,b)=>spans(a).some(x=>spans(b).some(y=>x[0]<=y[1]&&y[0]<=x[1]));
 const waiting=r=>['awaiting_partner','awaiting_supervisor'].includes(r.status);
 // An employee asks: the colleague accepts, then a manager approves. A manager confirms (confirm: true) and it applies at once.
 function createShiftChange(body,access,requestKey,prior){
  const mode=shiftMode(body.mode),direct=body.confirm===true;if(direct&&!access.canEdit)fail('Only Supervisor and above can change the schedule directly.',403);
  const id=direct?shiftSubject(body,access):access.employeeId;if(!direct&&body.employeeId&&body.employeeId!==id)fail('You can only change your own shift.',403);
  const date=validDate(body.date),returnDate=mode==='swap'?validDate(body.returnDate):null;if(mode==='give'&&body.returnDate!==undefined)fail('Give Away has only one date.');
  if(date<today()||returnDate&&returnDate<today())fail('Choose today or a future date.');
  if(prior){const r=JSON.parse(prior.data);if((r.createdBy||r.employeeId)!==access.employeeId||r.type!=='shift_change'||r.mode!==mode||r.employeeId!==id||r.partnerId!==body.partnerId||r.date!==date||(r.returnDate||null)!==returnDate||Boolean(r.direct)!==direct)fail('This reference was already used.',409);return view(r,access);}
  if(typeof body.partnerId!=='string'||body.partnerId===id)fail('Choose a different employee.');person(body.partnerId);
  const at=now().toISOString(),cells=shiftCells(id,body.partnerId,shiftDates(date,returnDate)),r={id:crypto.randomUUID(),employeeId:id,partnerId:body.partnerId,type:'shift_change',mode,date,...(returnDate?{returnDate}:{}),note:'',before:cells[date].own,cells,status:direct?'awaiting_supervisor':'awaiting_partner',createdAt:at,createdBy:access.employeeId,...(direct?{direct:true}:{})};
  r.warnings=shiftChanges(r,cells).warnings;
  if(!direct&&db.prepare('SELECT data FROM schedule_requests').all().map(row=>JSON.parse(row.data)).some(other=>other.type!=='timesheet'&&other.employeeId===id&&waiting(other)&&overlaps(r,other)))fail('You already have a pending request for this date.',409);
  db.prepare('INSERT INTO schedule_requests VALUES(?,?,?)').run(r.id,requestKey,JSON.stringify(r));audit(r,access.employeeId,'submitted',r);
  return view(direct?apply(r,access.employeeId):r,access);
 }
 const create=db.transaction((body,access)=>{
  person(access.employeeId);const requestKey=body.requestId;if(typeof requestKey!=='string'||!/^[0-9a-f-]{36}$/i.test(requestKey))fail('Invalid request reference.');const prior=db.prepare('SELECT data FROM schedule_requests WHERE request_key=?').get(requestKey);
  if(body.type==='shift_change')return createShiftChange(body,access,requestKey,prior);
  if(prior){const r=JSON.parse(prior.data);if(r.employeeId!==access.employeeId||r.type!==body.type||r.date!==body.date||(r.partnerId||null)!==(body.partnerId||null)||r.note!==String(body.note||'').trim()||(r.category||'')!==(body.category||'')||(r.endDate||'')!==(body.endDate||'')||(r.returnDate||'')!==(body.returnDate||'')||JSON.stringify(r.requestedDays||null)!==JSON.stringify(body.days?offChoices(requestDates(body.date,body.endDate||body.date),body.days):null))fail('This reference was already used.',409);return view(r,access);}
  // Older apps still offer it. Requests made before 2026-12-28 stay in the history.
  if(body.type==='trade')fail('Trade Shift is no longer available.',410);
  if(!['off','work','timesheet'].includes(body.type))fail('Choose Request Off, Shift Change, I Can Work or Report Time.');const date=validDate(body.date);if(body.type!=='timesheet'&&date<today())fail('Choose today or a future date.');
  if(typeof body.note!=='string'||body.note.length>1000)fail('Keep request notes under 1,000 characters.');
  if(body.type==='timesheet'&&(!['report_time','forgot_punch','forgot_punch_meal','request_fix_time','cross_account_call_in'].includes(body.category)||!body.note.trim()))fail('Choose a timesheet option and describe the correction.');
  if(body.endDate!==undefined&&body.type!=='off')fail('Date ranges are only available for Request Off.');const dates=requestDates(date,body.endDate===undefined?date:body.endDate);
  const day=read(date),before=day.assignments[access.employeeId]||null;
  if(body.type==='off'&&body.endDate===undefined&&!working(before))fail('Request Off requires a scheduled working shift.');if(body.type==='work'&&before&&before.code!=='X')fail('I Can Work is available only for Rest (X) or an unassigned date.');
  const r={id:crypto.randomUUID(),employeeId:access.employeeId,type:body.type,date,note:body.note.trim(),before,status:'awaiting_supervisor',createdAt:now().toISOString()};
  if(body.type==='off')r.requestedDays=offChoices(dates,body.days);
  if(body.type==='off'&&body.endDate!==undefined){r.endDate=body.endDate;r.beforeByDate=Object.fromEntries(dates.map(d=>[d,read(d).assignments[access.employeeId]||null]));}
  if(body.type==='timesheet')r.category=body.category;
  if(isTimesheetNotice(r)){r.status='notified';r.completedAt=r.createdAt;}
  const duplicate=!isTimesheetNotice(r)&&db.prepare('SELECT data FROM schedule_requests').all().map(row=>JSON.parse(row.data)).some(other=>(other.type==='timesheet')===(r.type==='timesheet')&&overlaps(r,other)&&other.employeeId===r.employeeId&&['awaiting_partner','awaiting_supervisor'].includes(other.status));if(duplicate)fail('You already have a pending request for this date.',409);
  db.prepare('INSERT INTO schedule_requests VALUES(?,?,?)').run(r.id,requestKey,JSON.stringify(r));audit(r,access.employeeId,'submitted',r);if(isTimesheetNotice(r))for(const p of roster().filter(p=>noticeRecipient(p.id)))db.prepare('INSERT INTO schedule_request_notifications VALUES(?,?,?,?,?,NULL)').run(crypto.randomUUID(),p.id,r.id,'notified',r.createdAt);return view(r,access);
 });
 const act=db.transaction((id,body,access)=>{
  const r=get(id);if(!visible(r,access))fail('Request not found.',404);person(r.employeeId);
  if(!['awaiting_partner','awaiting_supervisor'].includes(r.status))fail('This request has already been processed.',409);
  if(body.action==='cancel'&&r.employeeId===access.employeeId){r.status='cancelled';}
  else if(body.action==='decline'&&((r.status==='awaiting_partner'&&r.partnerId===access.employeeId)||(r.status==='awaiting_supervisor'&&canReview(r,access)))){if(typeof body.reason!=='string'||!body.reason.trim()||body.reason.length>1000)fail('Enter a rejection reason of up to 1,000 characters.');r.rejectionReason=body.reason.trim();r.status='declined';r.completedBy=access.employeeId;r.completedByName=actorName(access.employeeId);r.completedAt=now().toISOString();}
  else if(body.action==='confirm'&&r.type==='shift_change'&&r.status==='awaiting_partner'&&r.partnerId===access.employeeId){r.warnings=shiftRequestChanges(r).warnings;r.status='awaiting_supervisor';r.confirmedBy=access.employeeId;r.confirmedAt=now().toISOString();}
  else if(body.action==='approve'&&r.status==='awaiting_supervisor'&&r.type!=='trade'&&canReview(r,access)){return view(apply(r,access.employeeId,r.type==='off'?body.days:body.shift),access);}
  else fail('You cannot perform this action.',403);
  r.updatedAt=now().toISOString();save(r);if(r.status==='declined')notify(r,'declined');audit(r,access.employeeId,body.action,r);return view(r,access);
 });
 function config(access,period){if(!access.canEdit)fail('Only Supervisor and above can view weekly hours.',403);if(period)validDate(period);const start=summary.periodStart(period||today());return {...settings(),period:start,shifts:catalog(),employees:roster().map(p=>({id:p.id,name:p.nickname||p.name,accounts:groups.memberships(p)}))};}
 // Skills are no longer used. Saved ones stay stored, and are still accepted from older apps.
 const saveConfig=db.transaction((body,access)=>{
  if(!access.canEdit)fail('Only Supervisor and above can edit weekly hours.',403);person(body.employeeId);const current=settings();if(current.revision!==body.revision)fail('Settings changed. Reload before saving.',409);const available=new Set(catalog().map(s=>s.key)),previous=current.people[body.employeeId]||{},updated={...previous};
  if(body.capabilities!==undefined){if(!Array.isArray(body.capabilities))fail('Choose valid duty skills.');const codes=body.capabilities.map(key=>typeof key==='string'?key.split('|')[0]:'');if(codes.some(code=>!available.has(code)))fail('Choose valid duty skills.');updated.capabilities=[...new Set(codes)];}
  let start;
  if(body.secondaryWeeklyHours!==undefined){if(typeof body.secondaryWeeklyHours!=='number'||!Number.isFinite(body.secondaryWeeklyHours)||body.secondaryWeeklyHours<0||body.secondaryWeeklyHours>168)fail('Enter second-account hours from 0 to 168.');updated.secondaryWeeklyHours=body.secondaryWeeklyHours;}
  if(body.secondaryHours!==undefined){start=summary.periodStart(validDate(body.period));if(typeof body.secondaryHours!=='number'||!Number.isFinite(body.secondaryHours)||body.secondaryHours<0||body.secondaryHours>168)fail('Enter second-account hours from 0 to 168.');updated.secondaryHours={...previous.secondaryHours,[start]:body.secondaryHours};}
  if(body.shiftHours!==undefined){if(!body.shiftHours||Array.isArray(body.shiftHours)||typeof body.shiftHours!=='object')fail('Invalid duty hours.');for(const [key,hours] of Object.entries(body.shiftHours)){const code=key.split('|')[0];if(!available.has(code)||typeof hours!=='number'||!Number.isFinite(hours)||hours<0||hours>24)fail('Enter duty hours from 0 to 24.');current.hours[code]=hours;}}
  if(body.capabilities===undefined&&body.secondaryHours===undefined&&body.secondaryWeeklyHours===undefined&&body.shiftHours===undefined)fail('Choose weekly hours to save.');current.people[body.employeeId]=updated;db.prepare('UPDATE schedule_request_settings SET revision=revision+1,data=? WHERE id=1').run(JSON.stringify({version:2,people:current.people,hours:current.hours}));audit(null,access.employeeId,'settings',{employeeId:body.employeeId,period:start,settings:updated,hours:current.hours});return config(access,start);
 });
 const readNotifications=db.transaction((body,access)=>{if(!Array.isArray(body.ids)||body.ids.length>100||body.ids.some(id=>typeof id!=='string'))fail('Choose valid notifications.');for(const id of body.ids)db.prepare('UPDATE schedule_request_notifications SET seen_at=? WHERE id=? AND employee_id=?').run(now().toISOString(),id,access.employeeId);return list(access);});
 return {list,create,act,shiftOptions,config,saveConfig,week,catalog,readNotifications};
}

function applyAttendanceToSchedule({db,employees,record}){
 if(record.type!=='sick')return false;const employee=employees.get().employees.find(p=>p.id===record.employeeId);if(!employee||!groups.belongs(employee,{station:'LAX',account:'MU'}))return false;
 db.exec('CREATE TABLE IF NOT EXISTS staff_schedule_days(date TEXT PRIMARY KEY,revision INTEGER NOT NULL,data TEXT NOT NULL);CREATE TABLE IF NOT EXISTS schedule_attendance_events(reference TEXT PRIMARY KEY,date TEXT NOT NULL,employee_id TEXT NOT NULL,before_value TEXT,after_value TEXT NOT NULL)');
 return db.transaction(()=>{if(db.prepare('SELECT 1 FROM schedule_attendance_events WHERE reference=?').get(record.reference))return false;const row=db.prepare('SELECT * FROM staff_schedule_days WHERE date=?').get(record.date),data=JSON.parse(row?.data||'{"assignments":{}}'),before=data.assignments[record.employeeId]||null,after={code:'X',color:'#ff0000',remark:'Call Off / Sick'};data.assignments[record.employeeId]=after;db.prepare('INSERT INTO staff_schedule_days VALUES(?,?,?) ON CONFLICT(date) DO UPDATE SET revision=excluded.revision,data=excluded.data').run(record.date,(row?.revision||0)+1,JSON.stringify(data));db.prepare('INSERT INTO schedule_attendance_events VALUES(?,?,?,?,?)').run(record.reference,record.date,record.employeeId,JSON.stringify(before),JSON.stringify(after));return true;})();
}
module.exports={createScheduleRequests,applyAttendanceToSchedule,shiftKey};
