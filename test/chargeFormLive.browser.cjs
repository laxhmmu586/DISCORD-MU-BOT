const assert=require('node:assert/strict'),express=require('express'),Database=require('better-sqlite3');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright');
(async()=>{
 const db=new Database(':memory:'),app=express(),date='2026-11-30';let pax='45';app.use(express.json());
 const employees={...require('../has/server/employees').createEmployeeStore(db,{seed:[{id:'qa',name:'QA',eid:'qa',position:'Lead',station:'LAX',account:'MU'}]}),db};
 require('../has/server/briefing').registerBriefing(app,{employees,profiles:{linked:()=>employees.get().employees[0]},authenticate:async()=>({uid:'qa'}),booking:{read:async()=>({fields:{bookingJ:pax}})},etab:{read:async()=>({status:'unavailable'})},now:()=>new Date(date+'T20:00:00Z'),chargeLog:async()=>'>XS FSC\nRATE BSR 1CNY = 0.1500733 USD'});
 app.get('/fixture',(_,res)=>res.type('html').send(`<!doctype html><meta charset="utf-8"><link rel="stylesheet" href="/charge-form.css"><button id="briefing-charge-form">Charge Form</button><script>
 window.briefingToolContext={ready:true,direction:'departure',flight:'MU586',date:'${date}'};
 window.peopleApi=async(path,body)=>{const r=await fetch(path,{headers:{Authorization:'qa','Content-Type':'application/json'},...(body?{method:'POST',body:JSON.stringify(body)}:{})});const data=await r.json();if(!r.ok)throw Error(data.error);return data;};
 </script><script src="/charge-form-model.js"></script><script src="/charge-form.js"></script>`));
 app.use(express.static(require('node:path').resolve(__dirname,'../has/public')));
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 const browser=await chromium.launch({channel:'msedge',headless:true});
 try{
  const open=async()=>{const p=await browser.newPage();await p.clock.setFixedTime(new Date(date+'T20:00:00Z'));await p.goto('http://127.0.0.1:'+server.address().port+'/fixture');await p.locator('#briefing-charge-form').click();await p.locator('[data-charge-usd=biz3]').filter({hasText:'$3,020'}).waitFor();return p;};
  const first=await open(),second=await open(),high='biz3 USD price · 45 and above';
  await first.getByRole('button',{name:'Edit prices',exact:true}).click();
  await second.getByRole('button',{name:'Edit prices',exact:true}).click();await second.getByLabel(high,{exact:true}).fill('3480');await second.getByRole('button',{name:'Save prices',exact:true}).click();await second.locator('.charge-feedback').filter({hasText:'Shared prices saved.'}).waitFor();
  await first.waitForFunction(()=>document.querySelector('[data-price-id=biz3][data-price-tier=above45]')?.value==='3480',null,{timeout:12000});
  assert.equal(await first.locator('[data-charge-usd=biz3]').innerText(),'$3,480');
  pax='30';await first.locator('[data-charge-pricing]').filter({hasText:'J cabin PAX: 30'}).waitFor({timeout:12000});assert.equal(await first.locator('[data-charge-usd=biz0]').innerText(),'$1,100');assert.equal(await first.locator('[data-charge-usd=biz3]').innerText(),'$3,020');
  await first.getByLabel(high,{exact:true}).fill('3490');await second.getByRole('button',{name:'Edit prices',exact:true}).click();await second.getByLabel(high,{exact:true}).fill('3500');await second.getByRole('button',{name:'Save prices',exact:true}).click();await second.locator('.charge-feedback').filter({hasText:'Shared prices saved.'}).waitFor();
  await first.locator('.charge-feedback').filter({hasText:'Shared prices changed on another client.'}).waitFor({timeout:12000});assert.equal(await first.getByLabel(high,{exact:true}).inputValue(),'3490');
  await first.getByRole('button',{name:'Cancel',exact:true}).click();await first.getByRole('button',{name:'Edit prices',exact:true}).click();assert.equal(await first.getByLabel(high,{exact:true}).inputValue(),'3500');
  console.log('PASS: two open clients and editors synchronize saved prices; PAX 45 to 30 changes the tier; unsaved edits are preserved with a conflict notice.');
 }finally{await browser.close();server.closeAllConnections();server.close();db.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
