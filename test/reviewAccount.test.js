const test=require('node:test'),assert=require('node:assert');
const review=require('../reviewAccount');
const token=email=>'Bearer x.'+Buffer.from(JSON.stringify({email})).toString('base64url')+'.y';
test('spots only the review account',()=>{
 assert.equal(review.reviewer({headers:{authorization:token('Test@hm.com')}}),true);
 assert.equal(review.reviewer({headers:{authorization:token('lake@mu.com')}}),false);
 assert.equal(review.reviewer({headers:{}}),false);
});
test('masks passenger details but keeps tags, flights and counts',()=>{
 const out=review.mask({rows:[{bagTag:'MU123456',passengerName:'ZHANG SAN',flightNumber:'MU583',resolutionNote:'called pax',passengerCount:3,x:'mail a@b.com'}]},review.ALL_WORDS);
 const row=out.rows[0];
 assert.equal(row.bagTag,'MU123456');assert.equal(row.flightNumber,'MU583');assert.equal(row.passengerCount,3);
 assert.notEqual(row.passengerName,'ZHANG SAN');assert.notEqual(row.resolutionNote,'called pax');assert.ok(!row.x.includes('a@b.com'));
});
test('briefing keeps staff names',()=>{
 assert.equal(review.mask({staff:[{name:'Norma'}]},review.PASSENGER_WORDS).staff[0].name,'Norma');
});
test('blocks writes and masks JSON for the review account',()=>{
 const res={headers:{},set(){return this;},status(c){this.code=c;return this;},json(v){this.body=v;return this;},write(){},getHeader(){return '';}};
 review.middleware({headers:{authorization:token('test@hm.com')},method:'POST',path:'/cbs-email'},res,()=>assert.fail('should block'));
 assert.equal(res.code,403);
 let passed=false;review.middleware({headers:{authorization:token('test@hm.com')},method:'POST',path:'/notification-api/device'},res,()=>{passed=true;});
 assert.ok(passed);
});
test('hides airline record dumps and titled passenger names',()=>{
 const dump='PR: MU583/20DEC26\n 1. LIAN/FENGMR WA3\nPSPT-EN6380587/CHN/26SEP81/M/';
 const out=review.mask({updateEvents:[{fields:[['Record - PNR',dump],['Color','WT White']]}],history:['Update | Record - PNR: '+dump],line:'pax LIAN/FENGMR LAX/PVG'},review.ALL_WORDS);
 const text=JSON.stringify(out);
 assert.ok(!text.includes('EN6380587'));assert.ok(!text.includes('LIAN/FENG'));assert.ok(text.includes('LAX/PVG'));
 assert.equal(out.updateEvents[0].fields[1][1],'WT White');
});
test('report rows: no name or ticket in the row key, ticket number, EMD or text; keys stay different',()=>{
 const row=(name,ticket)=>({key:`inad|2026-12-21|MU586|${name}|001|${ticket}`,ticketNumber:ticket,emd:ticket,detail:'TKT '+ticket+' reissued',phoneNumber:'3105551234',flightNumber:'MU586',passengerNumber:'12'});
 const {rows}=review.mask({rows:[row('ZHANG/SAN','7812345678901'),row('LI/SI','781-2345678902')],step:{key:'fsc'}},review.ALL_WORDS),text=JSON.stringify(rows);
 assert(!/ZHANG|LI\/SI|78123456|781-23456|310555/.test(text),text);
 assert.notEqual(rows[0].key,rows[1].key);assert.equal(rows[0].flightNumber,'MU586');assert.equal(rows[0].passengerNumber,'12');
 assert.equal(review.mask({key:'fsc'},review.ALL_WORDS).key,'fsc');
});
test('without an approved device: reads what Flight Control and Report show, masked, and nothing else',async t=>{
 const express=require('express'),{createApiGuard}=require('../desktopProtection');
 const app=express();app.use(review.middleware);
 // The guard verifies the sign-in: a made-up token with the review email gets nothing.
 app.use(createApiGuard({devicesFile:'/none',authenticate:async req=>{const [,part,sign]=req.get('Authorization').split('.');if(sign!=='y')throw Error('login');return {uid:'u',email:JSON.parse(Buffer.from(part,'base64url')).email};}}));
 let reached=0;app.use((req,res)=>{reached++;res.json({passengerName:'ZHANG SAN',flightNo:'MU586'});});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>{server.closeAllConnections();server.close();});
 const base='http://127.0.0.1:'+server.address().port,get=(path,authorization,options={})=>fetch(base+path,{...options,headers:{authorization,'Content-Type':'application/json'}});
 const demo=token('test@hm.com');
 for(const path of ['/search?q=SY%20MU586&core=1','/dashboard-snapshot?flightNo=MU586','/flight-sy?flightNo=MU586','/sy-live-stream','/warning-acknowledgements','/cbs-missing-bags','/reissue-report','/psm-report?from=1','/vip-report','/inad-report','/sales-details-report','/reports/version']){
  const response=await get(path,demo);assert.equal(response.status,200,path);assert(!(await response.text()).includes('ZHANG'),path);
  assert.equal((await get(path,token('agent@mu.com'))).status,403,path);
  assert.equal((await get(path,demo.replace(/y$/,'forged'))).status,403,path);
 }
 for(const path of ['/search?q=BN001','/search?q=SYSTEM','/sales-report/download','/stored-report','/notes','/record-scan','/cbs-cases'])assert.equal((await get(path,demo)).status,403,path);
 reached=0;
 const big=JSON.stringify({attachments:'x'.repeat(3e6)});
 for(const [path,status,key] of [['/transit-240',200,'ok'],['/contact-form-submissions',201,'created'],['/cbs-cases',201,'created']]){
  const response=await get(path,demo,{method:'POST',body:big});assert.equal(response.status,status,path);assert.equal((await response.json())[key],true,path);
 }
 for(const path of ['/nextday-info/send','/cbs-cases/12/update','/warning-acknowledgements','/cbs-scan'])assert.equal((await get(path,demo,{method:'POST',body:'{}'})).status,403,path);
 assert.equal(reached,0,'no write reaches the app');
 assert.equal((await fetch(base+'/cbs-cases',{method:'POST',body:'{}'})).status,200);assert.equal(reached,1,'a passenger report still goes through');
});
