const test=require('node:test'),assert=require('node:assert/strict'),Database=require('better-sqlite3'),express=require('express');
const {createEmployeeStore}=require('../has/server/employees'),{createProfileStore}=require('../has/server/employeeProfiles');
const {createPushService}=require('../has/server/approvalPush'),{registerBriefing}=require('../has/server/briefing'),{createPositionReminder}=require('../has/server/positionReminder');
function fixture(t){
 const db=new Database(':memory:');db.exec('CREATE TABLE employee_avatars(employee_id TEXT PRIMARY KEY,data TEXT NOT NULL)');
 const seed=['bag','spot','bridge','arrival','other','late'].map(id=>({id,name:id+' person',eid:id,position:'Agent',station:'LAX',account:'MU',loginId:id+'@example.test',attach:false,detach:false,spotter:false}));
 const employees={...createEmployeeStore(db,{seed}),db},profiles=createProfileStore(employees);
 const sent=[],push=createPushService({db,env:{},send:async(token,payload)=>sent.push({token,...payload})});
 for(const row of seed){profiles.status({uid:row.id,email:row.loginId,provider:'password'});db.prepare('INSERT INTO notification_tokens VALUES(?,?,?,?,?,?,?,?,1)').run(row.id,row.id,row.id,row.id,'ios-app','','now','now');}
 const clock={at:'2026-12-25T17:59:00Z'},now=()=>new Date(clock.at); // 9:59 in Los Angeles
 const briefing=registerBriefing(express(),{employees,profiles,now}),reminder=createPositionReminder({employees,profiles,briefing,push,now,intervalMs:0});
 const save=(date,flight,fields)=>db.prepare('INSERT OR REPLACE INTO briefing_records VALUES(?,?,?,?,?)').run(date,flight,JSON.stringify(fields),clock.at,'test');
 t.after(()=>{reminder.close();push.close();db.close();});
 return {sent,save,at:value=>clock.at=value,run:async()=>{reminder.tick();await push.flush();return sent.splice(0);}};
}
const departure={__direction:'departure',gateBag:'bag person',spotter:'spot person\nbag person',departureJetBridge:'bridge person'};
test('at 10:00 the three departure positions are told once, nobody else',async t=>{
 const f=fixture(t);f.save('2026-12-25','MU586',departure);f.save('2026-12-25','MU583',{__direction:'arrival',jetBridge:'arrival person'});f.save('2026-12-26','MU586',{__direction:'departure',gateBag:'other person'});
 assert.deepEqual(await f.run(),[]);
 f.at('2026-12-25T18:00:10Z');const sent=await f.run();
 assert.deepEqual(sent.map(s=>[s.token,s.title,s.body]).sort(),[['bag','Your position today','Gate Bag / Boxcount, Spotter / Boxcount · MU586'],['bridge','Your position today','Jet-Bridge · MU586'],['spot','Your position today','Spotter / Boxcount · MU586']]);
 assert.equal(sent[0].url,'/briefing');assert.deepEqual(await f.run(),[]);
});
test('a change after 10:00 reaches the new person until 12:00; summer time is 10:00 too',async t=>{
 const f=fixture(t);f.save('2026-12-25','MU586',departure);f.at('2026-12-25T18:00:10Z');await f.run();
 f.save('2026-12-25','MU586',{...departure,departureJetBridge:'late person'});f.at('2026-12-25T18:46:00Z');assert.deepEqual((await f.run()).map(s=>s.token),['late']);
 f.save('2026-12-25','MU586',{...departure,departureJetBridge:'other person'});f.at('2026-12-25T20:00:00Z');assert.deepEqual(await f.run(),[]);
 f.save('2026-07-01','MU586',{__direction:'departure',spotter:'spot person'});f.at('2026-07-01T16:59:00Z');assert.deepEqual(await f.run(),[]);f.at('2026-07-01T17:00:00Z');assert.deepEqual((await f.run()).map(s=>s.token),['spot']);
});
