const test=require('node:test'),assert=require('node:assert/strict'),Database=require('better-sqlite3');
const {registerBriefing}=require('../has/server/briefing'),{createEmployeeStore}=require('../has/server/employees');
test('employee-sheet export uses the same scoped prices as Charge Form, overriding old reference text',async t=>{
 const db=new Database(':memory:');t.after(()=>db.close());
 const employees={...createEmployeeStore(db,{seed:[{id:'lead',name:'lead',eid:'lead',position:'Lead',station:'LAX',account:'MU'}]}),db},routes=new Map();
 const app={use(){},get(p,h){routes.set('GET '+p,h);},post(p,h){routes.set('POST '+p,h);}};
 registerBriefing(app,{employees,profiles:{},etab:{read:async()=>({status:'unavailable'})},booking:{read:async(date,flight)=>({fields:date==='2026-12-07'&&flight==='MU586'?{bookingJ:'52'}:date==='2026-12-07'?{bookingJ:'30'}:{}})},now:()=>new Date('2026-12-07T20:00:00Z')});
 db.prepare('UPDATE briefing_reference SET data=? WHERE id=1').run(JSON.stringify(Object.fromEntries([30,32,34,36,39,41].map(i=>['price.'+i,'check charge form']))));
 const saved=JSON.parse(db.prepare('SELECT data FROM briefing_charge_prices').get().data);
 db.prepare('UPDATE briefing_charge_prices SET data=?').run(JSON.stringify({prices:saved.prices||saved,above45:{biz0:1500,biz1:2700,biz2:3200,biz3:3480}}));
 const request=async(path,query)=>{const out={};await routes.get('GET '+path)({query,briefingAccess:{name:'lead',employeeId:'lead',canEditDepartureDefaults:true,canEditBriefing:true}},{json(data){out.data=data;},status(code){out.status=code;return this;}});assert.equal(out.status,undefined,JSON.stringify(out));return out.data;};
 for(const [date,flight,expected] of [['2026-12-07','MU586',1500],['2026-12-07','MU578',1100],['2026-12-08','MU586',null]]){
  const query={date,flight,direction:'departure'},quote=await request('/briefing-api/charge-form',query),sheet=await request('/briefing-api/employee-sheet',query);
  assert.equal(quote.prices.biz0,expected??undefined);assert(!sheet.html.includes('check charge form'));
  for(const id of ['biz0','biz1','biz2','biz3','first0','first1']){const amount=quote.prices[id],text=sheet.html.replace(/<[^>]+>/g,'').replace(/\s/g,'');assert(text.includes(typeof amount==='number'?'$'+Math.round(amount).toLocaleString('en-US'):'Priceunavailable'),date+' '+flight+' '+id);}
 }
});
