'use strict';
// Who is told of a DENIED form. The station manager and the Business Manager and Supervisors of LAX MU
// review it (Acknowledge, comment); the other listed @mu.com logins get a copy they can only read.
const {normalize}=require('./has/public/employee-positions'),{belongs}=require('./has/public/employee-account-groups');
const POSITIONS=['Business Manager','Senior Supervisor','Supervisor'];
const isMu=email=>/^[^@\s]+@mu\.com$/i.test(String(email||'').trim());
const isStationManager=email=>String(email||'').trim().toLowerCase()===(process.env.STATION_MANAGER_EMAIL||'kk@mu.com').trim().toLowerCase();
function createReviewers({employees,profiles,push,auth=require('./has/server/pbbAuth')}){
 // An employee is one reviewer, whichever of their logins they use.
 const employee=uid=>{
  const row=profiles.linked({uid,email:''}),position=normalize(row?.position);
  return row&&!row.accountDisabled&&POSITIONS.includes(position)&&belongs(row,{station:'LAX',account:'MU'})?{id:'employee:'+row.id,name:row.name,role:position,reviews:true}:null;
 };
 const mu=(uid,email)=>isStationManager(email)?{id:'station-manager',name:email.trim().toLowerCase(),role:'Station Manager',reviews:true}:{id:'login:'+uid,name:email.trim().toLowerCase(),role:'CC',reviews:false};
 // The person behind a verified sign-in; null when the form is not for them. An @mu.com address
 // alone proves nothing: it must be a listed login (isEmployee).
 const of=user=>user?.uid?employee(user.uid)||(isMu(user.email)&&auth.isEmployee(user)?mu(user.uid,user.email):null):null;
 // Everyone, with their logins. An @mu.com login is known once its iPhone has registered for notifications.
 function all(){
  const people=new Map([['station-manager',{id:'station-manager',name:'',role:'Station Manager',reviews:true,uids:[]}]]);
  const add=(uid,person)=>{if(!person)return;const known=people.get(person.id);people.set(person.id,{...person,uids:[...(known?.uids||[]),uid]});};
  const linked=new Set(employees.db.prepare('SELECT uid FROM employee_accounts').all().map(row=>row.uid));
  for(const uid of linked)add(uid,employee(uid));
  for(const {uid,email} of push?.viewers()||[])add(uid,employee(uid)?null:of({uid,email}));
  return [...people.values()];
 }
 return {of,all};
}
module.exports={createReviewers,isMu};
