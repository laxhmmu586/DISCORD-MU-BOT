'use strict';
// Who is told of a DENIED form and reviews it (Acknowledge, comment): the station manager, nobody else.
const stationManager=()=>(process.env.STATION_MANAGER_EMAIL||'kk@mu.com').trim().toLowerCase();
const isStationManager=email=>String(email||'').trim().toLowerCase()===stationManager();
function createReviewers({push,auth=require('./has/server/pbbAuth')}){
 const person={id:'station-manager',name:stationManager(),role:'Station Manager',reviews:true};
 // The address alone proves nothing: it must be a listed login (isEmployee).
 const of=user=>user?.uid&&isStationManager(user.email)&&auth.isEmployee(user)?person:null;
 // With the logins, known once the iPhone of the station manager has registered for notifications.
 const all=()=>[{...person,uids:(push?.viewers()||[]).filter(of).map(user=>user.uid)}];
 return {of,all};
}
module.exports={createReviewers,isStationManager};
