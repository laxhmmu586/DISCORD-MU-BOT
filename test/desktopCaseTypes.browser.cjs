// node test/desktopCaseTypes.browser.cjs <3.1.4 web folder> [screenshot folder]
// The 3.1.4 LBS page with cbs-case-types.cjs applied, against invented cases.
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),{chromium}=require('playwright');
const web=path.resolve(process.argv[2]),shots=process.argv[3],html=require('../scripts/desktop-3.0.0/hotfix/cbs-case-types.cjs').apply(fs.readFileSync(path.join(web,'cbs.html'),'utf8'));
const modules=require('../cbsModules');
const ev=(key,day)=>({key,title:key,at:`2026-11-${day}T18:00:00Z`,fields:[]});
let row=1;const pir=(caseType,tag,submitted,updated,status,updateEvents)=>({rowNumber:++row,source:'pir',caseType,bagTag:tag,passengerName:'TEST',status,submittedAt:`2026-11-${submitted}T18:00:00Z`,updatedAt:`2026-11-${updated}T18:00:00Z`,updateEvents});
const passenger=[
 pir('AHL','MU000001','09','10','Closed',[ev('closed','10')]),
 pir('AHL','MU000002','01','28','Closed',[ev('closed','20'),ev('comment','28')]),
 pir('AHL','MU000003','02','27','Closed - Lost',[ev('lost','15'),ev('comment','27')]),
 pir('AHL','MU000004','03','12','Closed',[]),
 {...pir('WRONG BAGGAGE PICKUP','MU000005','04','18','Closed',[ev('closed','18')]),source:'wrongBaggage'},
 pir('DPR','MU000011','08','26','Closed - WorldTracer',[ev('worldtracer','11'),ev('comment','26')]),
 pir('DPR','MU000012','05','25','Closed',[ev('closed','06'),ev('reopen','07'),ev('closed','25')]),
 pir('AHL','MU000006','06','06','Open',[]),pir('DPR','MU000013','07','07','Open',[]),
];
const bag=(tag,created,resolved,extra)=>({rowNumber:++row,bagTag:tag,location:'Office',createdAt:`2026-11-${created}T18:00:00Z`,resolvedAt:resolved&&`2026-11-${resolved}T18:00:00Z`,resolution:resolved&&'case-close',updateEvents:[],...extra});
const unload={status:'Not load bags',bagType:'Not load bags',flightDate:'2026-11-06',flightNumber:'MU586'};
const onhand=[bag('MU000021','20','21'),bag('MU000022','01','24'),bag('MU000023','10','12'),bag('MU000031','05','06',unload),bag('MU000032','02','19',unload),bag('MU000024','05','')];
(async()=>{
 const browser=await chromium.launch(),page=await browser.newPage({viewport:{width:1440,height:900},deviceScaleFactor:shots?2:1,timezoneId:'America/Los_Angeles'}),errors=[];let revision=1;const calls=[];
 page.on('pageerror',e=>errors.push(e.message));
 await page.addInitScript(()=>{const user={uid:'t',email:'t@mu.com',providerData:[],getIdToken:async()=>'t'};const state={currentUser:user,onAuthStateChanged:f=>{setTimeout(()=>f(user));return()=>{};},onIdTokenChanged:f=>{setTimeout(()=>f(user));return()=>{};}};Object.defineProperty(window,'firebase',{value:{apps:[{}],auth:()=>state},writable:false});sessionStorage.setItem('mufc-desktop-mode','online');});
 await page.route('**/*',route=>{
  const u=new URL(route.request().url()),q=Object.fromEntries(u.searchParams),json=body=>route.fulfill({json:body,headers:{'access-control-allow-origin':'*'}});
  if(u.hostname==='client.test'){
   if(u.pathname==='/cbs.html')return route.fulfill({contentType:'text/html',body:html});
   const file=path.join(web,u.pathname);return fs.existsSync(file)&&fs.statSync(file).isFile()?route.fulfill({path:file}):route.fulfill({status:404,body:''});
  }
  if(u.pathname==='/cbs-revision')return json({revision,modules:{'passenger:closed':revision},summary:{caseCounts:modules.counts(passenger,onhand),missingOpenCount:0,rushMissingWorldTracer:0}});
  if(u.pathname==='/cbs-cases'){calls.push(u.search);return json(modules.select(passenger,q));}
  if(u.pathname==='/cbs-unresolved-baggage')return json(modules.select(onhand,q,'onhand'));
  if(u.pathname==='/cbs-live-stream')return route.abort();
  if(route.request().resourceType()==='script')return route.fulfill({contentType:'text/javascript',body:''});
  return json({rows:[],records:[]});
 });
 await page.goto('http://client.test/cbs.html');
 const tags=id=>page.$$eval(`${id} .case-summary-row`,rows=>rows.map(r=>r.innerText.match(/MU\d{6}/)[0].slice(-2)).join(' '));
 const expect=async(id,want)=>{await page.waitForFunction(([id,want])=>[...document.querySelectorAll(`${id} .case-summary-row`)].map(r=>r.innerText.match(/MU\d{6}/)[0].slice(-2)).join(' ')===want,[id,want],{timeout:5000}).catch(async()=>assert.equal(await tags(id),want));};
 const buttons=()=>page.$$eval('#open-cases-card .case-stat-card',all=>all.filter(b=>b.offsetParent).map(b=>b.innerText.replace(/\s+/g,' ').trim()+(b.classList.contains('is-active')?'*':'')));
 const shot=async name=>{if(shots)await page.screenshot({path:path.join(shots,name+'.png')});};
 const click=name=>page.locator('#open-cases-card .case-stat-card:visible',{hasText:name}).click();
 await expect('#cases-output','06');assert.deepEqual(await buttons(),['AHL 1*','DPR 1','OHL 1','Unload Bag 0']);await shot('open');
 await click('DPR');await expect('#cases-output','13');await click('AHL');await expect('#cases-output','06');
 // From On-hand straight to Closed Case: AHL and DPR are counted without opening them.
 await click('OHL');await page.locator('#closed-cases-tab').click();
 await expect('#unresolved-baggage-output','22 21 23');
 await page.waitForFunction(()=>document.querySelector('[data-case-type-count="AHL"]').textContent==='5');
 assert.deepEqual(await buttons(),['AHL 5','DPR 2','OHL 3*','Unload Bag 2']);
 await click('Unload Bag');await expect('#bag-room-unload-output','32 31');await shot('unload');
 await click('AHL');await expect('#cases-output','02 05 03 04 01');assert.match(await page.locator('[data-case-panel=passenger] h2').innerText(),/AHL\s*\(5\)/);await shot('ahl');
 const before=calls.length;await click('DPR');await expect('#cases-output','12 11');assert.equal(calls.length,before);assert.match(await page.locator('[data-case-panel=passenger] h2').innerText(),/DPR\s*\(2\)/);
 assert.deepEqual(await buttons(),['AHL 5','DPR 2*','OHL 3','Unload Bag 2']);await shot('dpr');
 await page.locator('#case-search').fill('MU000003');assert.match(await page.locator('#cases-output').innerText(),/1 found under AHL/);await page.locator('#case-search').fill('');
 // A case closed by someone else while OHL is open changes the AHL number.
 await click('OHL');passenger.push(pir('AHL','MU000007','10','29','Closed',[ev('closed','29')]));revision++;await page.evaluate(()=>window.cbsDataCache.check());
 await page.waitForFunction(()=>document.querySelector('[data-case-type-count="AHL"]').textContent==='6');
 await click('AHL');await expect('#cases-output','07 02 05 03 04 01');
 await page.locator('#closed-month').fill('2026-10');await page.waitForFunction(()=>document.querySelector('[data-case-type-count="AHL"]').textContent==='0');
 await page.setViewportSize({width:1100,height:800});await shot('narrow');assert.equal(await page.evaluate(()=>document.querySelector('.case-summary-cards').scrollWidth<=document.querySelector('.case-summary-cards').clientWidth+1),true);
 await page.locator('#open-cases-tab').click();await expect('#cases-output','06');
 // Open Case on the OHL tab keeps the numbers.
 await click('OHL');await expect('#unresolved-baggage-output','24');assert.deepEqual(await buttons(),['AHL 1','DPR 1','OHL 1*','Unload Bag 0']);
 assert.deepEqual(errors,[]);await browser.close();console.log('ok');
})().catch(e=>{console.error(e);process.exit(1);});
