// Every day at 10:00 in Los Angeles: tells today's Gate Bag, Spotter and Jet-Bridge people of the
// departure briefing which position they have. The arrival's Jet-Bridge is over by then.
// Someone who is assigned or moved after 10:00 is told at once, until 12:00.
const {allowed}=require('./staffSchedule'),{localDate,wallTime}=require('./notificationSchedule'),{gate,assignmentNames}=require('../public/briefing-fields');
const ZONE='America/Los_Angeles',START='10:00',END='12:00',source='position_reminder';
const POSITIONS=gate.filter(([field])=>['gateBag','spotter','departureJetBridge'].includes(field));
function createPositionReminder({employees,profiles,briefing,push,now=()=>new Date(),intervalMs=30000}){
 const db=employees.db;
 /** Employee id -> the names of their positions on this flight. */
 function assignments(date,flight){
  const item=briefing.record({date,flight}),result=new Map();if(item.direction!=='departure')return result;
  const staff=employees.get().employees.filter(allowed);
  for(const [field,label] of POSITIONS)for(const name of assignmentNames(item.fields[field])){
   const matches=staff.filter(employee=>employee.name===name);if(matches.length!==1)continue;
   const id=matches[0].id;result.set(id,[...(result.get(id)||[]),item.fields[field+'Label']||label]);
  }
  return result;
 }
 const accounts=()=>db.prepare('SELECT uid,provider FROM employee_accounts').all();
 const positionsOf=({uid,provider},assigned)=>assigned.get(profiles.linked({uid,email:'',provider})?.id);
 const stageOf=positions=>JSON.stringify(positions);
 push?.resolvers.set(source,(uid,id)=>{
  const [date,flight]=id.split('|'),account=accounts().find(row=>row.uid===uid);
  if(!account||date!==localDate(now(),ZONE))return null;
  const positions=positionsOf(account,assignments(date,flight));return positions?{stage:stageOf(positions)}:null;
 });
 function tick(){
  if(!push)return;
  const at=+now(),date=localDate(at,ZONE);if(at<wallTime(date,START,ZONE)||at>=wallTime(date,END,ZONE))return;
  for(const {flight} of db.prepare('SELECT flight FROM briefing_records WHERE date=? ORDER BY flight').all(date)){
   const assigned=assignments(date,flight);if(!assigned.size)continue;
   for(const account of accounts()){
    const positions=positionsOf(account,assigned);if(!positions)continue;
    const id=date+'|'+flight,stage=stageOf(positions);
    push.enqueue(source,id,stage,account.uid,{type:source,source,notificationKey:source,station:'LAX',account:'MU',requestId:id,approvalStage:stage,title:'Your position today',body:positions.join(', ')+' · '+flight,url:'/briefing'});
   }
  }
 }
 const timer=intervalMs?setInterval(()=>{try{tick();}catch{console.error('Position reminder processing failed');}},intervalMs):null;timer?.unref();
 return {tick,assignments,close(){clearInterval(timer);push?.resolvers.delete(source);}};
}
module.exports={createPositionReminder};
