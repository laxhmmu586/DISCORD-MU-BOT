// Coming Late and Call Off / Sick: tells every Lead and above of the employee's account at once.
// There is nothing to approve. The reason stays out of the message, because it shows on a locked phone.
const groups=require('../public/employee-account-groups'),positions=require('../public/employee-positions');
const source='attendance',stage='submitted',MU={station:'LAX',account:'MU'};
const LEAD_AND_ABOVE=new Set(positions.groups.find(group=>group.label==='Station operations').positions.filter(position=>position!=='Agent'));
/** The account whose team is told. Like the Schedule, MU goes first for someone who works for several accounts. */
const scopeOf=employee=>groups.belongs(employee,MU)?MU:groups.scope(employee);
const receives=(person,employee)=>Boolean(person&&person.id!==employee.id&&LEAD_AND_ABOVE.has(positions.normalize(person.position))&&groups.belongs(person,scopeOf(employee)));
const day=date=>new Intl.DateTimeFormat('en-US',{weekday:'short',month:'short',day:'numeric',timeZone:'UTC'}).format(new Date(date+'T00:00:00Z'));
function message(record,employee){
 const name=String(employee.nickname||'').trim()||employee.name;
 return record.type==='late'
  ?{title:'Coming Late',body:name+' is coming late on '+day(record.date)+'. Expected arrival: '+record.arrivalTime+'.'}
  :{title:'Call Off / Sick',body:name+' called off / sick for '+day(record.date)+'.'};
}
/** findRecord(reference) returns the saved request. Returns notify(record); a repeated call sends nothing twice. */
function createAttendancePush({employees,profiles,findRecord}){
 const db=employees.db,push=db&&require('./approvalPush').getPushService(db);if(!push)return ()=>{};
 const accounts=()=>db.prepare('SELECT uid,provider FROM employee_accounts').all();
 const employeeOf=record=>record&&employees.get().employees.find(row=>row.id===record.employeeId);
 const recipient=({uid,provider},employee)=>receives(profiles.linked({uid,email:'',provider}),employee);
 push.resolvers.set(source,(uid,reference)=>{
  const employee=employeeOf(findRecord(reference)),account=accounts().find(row=>row.uid===uid);
  return employee&&account&&recipient(account,employee)?{stage}:null;
 });
 const enqueue=db.transaction(record=>{
  const employee=employeeOf(record);if(!employee)return;
  const payload={type:'attendance_notice',source,notificationKey:source,...scopeOf(employee),requestId:record.reference,approvalStage:stage,...message(record,employee),url:'/schedule'};
  for(const account of accounts())if(recipient(account,employee))push.enqueue(source,record.reference,stage,account.uid,payload);
 });
 return record=>{
  enqueue(record);
  setImmediate(()=>{if(db.open)push.flush().catch(()=>console.error('Attendance push processing failed'));});
 };
}
module.exports={createAttendancePush};
