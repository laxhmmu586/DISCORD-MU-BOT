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
