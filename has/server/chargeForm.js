const model=require('../public/charge-form-model');
const upgradeKeys=model.groups.business.map(item=>item.id);
const above45Defaults={biz0:1500,biz1:2700,biz2:3200,biz3:3020};
const subset=(prices,keys)=>Object.fromEntries(keys.map(key=>[key,prices[key]]));
function validPrices(prices,keys){
 return prices&&typeof prices==='object'&&!Array.isArray(prices)&&Object.keys(prices).length===keys.length&&
  keys.every(key=>Object.hasOwn(prices,key)&&typeof prices[key]==='number'&&Number.isFinite(prices[key])&&
   prices[key]>=0&&prices[key]<=1000000&&Math.abs(prices[key]*100-Math.round(prices[key]*100))<=0.000001);
}
function createChargeForm({db,now=()=>new Date(),getLog=()=>require('../../googleDrive').getLatestFlightLog()}){
 db.exec('CREATE TABLE IF NOT EXISTS briefing_charge_prices(id INTEGER PRIMARY KEY CHECK(id=1),revision INTEGER NOT NULL,data TEXT NOT NULL,updated_at TEXT,updated_by TEXT)');
 db.prepare('INSERT OR IGNORE INTO briefing_charge_prices VALUES(1,0,?,NULL,NULL)').run(JSON.stringify(model.defaults));
 const read=()=>{const row=db.prepare('SELECT * FROM briefing_charge_prices WHERE id=1').get();const stored=JSON.parse(row.data);return {revision:row.revision,prices:stored.prices||stored,above45:subset(stored.above45||above45Defaults,upgradeKeys),updatedAt:row.updated_at,updatedBy:row.updated_by};};
 const save=db.transaction((body,access)=>{
  const current=read(),prices=body.prices,submitted=body.above45===undefined?current.above45:body.above45;
  // Older clients may submit the retired First tier. Keep First prices unified.
  const legacy=submitted&&typeof submitted==='object'&&!Array.isArray(submitted)&&Object.keys(submitted).length===6&&['first0','first1'].every(key=>Object.hasOwn(submitted,key));
  const above45=legacy?subset(submitted,upgradeKeys):submitted;
  if(!validPrices(prices,Object.keys(model.defaults))||!validPrices(above45,upgradeKeys))throw Object.assign(Error('Enter a valid price for each item (up to two decimals).'),{status:400});
  if(body.revision!==current.revision)throw Object.assign(Error('Prices changed. Reopen Charge Form before saving.'),{status:409});
  const data=JSON.stringify({prices,above45}),at=now().toISOString();db.prepare('UPDATE briefing_charge_prices SET revision=revision+1,data=?,updated_at=?,updated_by=? WHERE id=1').run(data,at,access.name);
  db.prepare('INSERT INTO briefing_audit(date,flight,field,before_value,after_value,employee_id,at) VALUES(NULL,NULL,?,?,?,?,?)').run('charge-prices',JSON.stringify({prices:current.prices,above45:current.above45}),data,access.employeeId,at);return read();
 });
 const today=()=>require('../../etabAdvisory').localDate(now());
 db.exec('CREATE TABLE IF NOT EXISTS briefing_charge_exchange(date TEXT PRIMARY KEY,revision INTEGER NOT NULL,rate TEXT NOT NULL,source TEXT NOT NULL,updated_at TEXT NOT NULL,updated_by TEXT NOT NULL)');
 const readExchange=(date=today())=>{const row=db.prepare('SELECT * FROM briefing_charge_exchange WHERE date=?').get(date);return row?{status:'available',date,revision:row.revision,rate:row.rate,source:row.source}:{status:'unavailable',date,revision:0,rate:'',source:'XS FSC'};};
 const saveExchange=db.transaction((body,access)=>{
  const date=today(),rate=String(body.rate??'').trim(),current=readExchange(date);
  if(body.date!==date)throw Object.assign(Error('The day changed. Reopen Charge Form to load today’s exchange rate.'),{status:409});
  if(!/^\d+(?:\.\d{1,12})?$/.test(rate)||Number(rate)<=0||Number(rate)>100)throw Object.assign(Error('Enter a positive USD / CNY exchange rate.'),{status:400});
  if(body.revision!==current.revision)throw Object.assign(Error('Today’s exchange rate changed. Reload it before saving.'),{status:409});
  const at=now().toISOString();db.prepare('INSERT INTO briefing_charge_exchange VALUES(?,?,?,?,?,?) ON CONFLICT(date) DO UPDATE SET revision=excluded.revision,rate=excluded.rate,source=excluded.source,updated_at=excluded.updated_at,updated_by=excluded.updated_by').run(date,current.revision+1,rate,'Manual',at,access.name);
  db.prepare('INSERT INTO briefing_audit(date,flight,field,before_value,after_value,employee_id,at) VALUES(?,NULL,?,?,?,?,?)').run(date,'charge-exchange',JSON.stringify(current),JSON.stringify({rate}),access.employeeId,at);return readExchange(date);
 });
 const pending=new Map();
 async function exchange(){
  const date=today(),saved=readExchange(date);if(saved.status==='available')return saved;
  if(!pending.has(date))pending.set(date,(async()=>{let timer;try{
   const log=await Promise.race([Promise.resolve().then(getLog),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('FSC lookup timeout')),8000);})]);
   const rate=require('../../googleDrive').extractFscExchangeRate(log);
   if(rate&&Number(rate)>0&&today()===date)db.prepare('INSERT OR IGNORE INTO briefing_charge_exchange VALUES(?,1,?,?,?,?)').run(date,rate,'XS FSC',now().toISOString(),'XS FSC log');
  }catch{}finally{clearTimeout(timer);pending.delete(date);}return readExchange();})());
  return pending.get(date);
 }
 function quote(state,bookingJ,canEdit){
  const value=String(bookingJ??'');
  const pax=/^\d{1,3}$/.test(value)?Number(value):null;
  const tier=pax===null?null:pax>=45?'above45':'atMost45';
  const prices={...state.prices,...(tier==='above45'?state.above45:{})};
  if(tier===null)for(const key of upgradeKeys)delete prices[key];
  return {revision:state.revision,prices,pricing:{pax,tier},canEdit,
   ...(canEdit?{priceSettings:{prices:state.prices,above45:subset(state.above45,upgradeKeys)}}:{})};
 }
 return {read,save,quote,exchange,readExchange,saveExchange};
}
module.exports={createChargeForm};
