// node test/desktopTracking.browser.cjs <3.1.4 web folder> [screenshot folder]
// Flight Control of 3.1.4 with flight-tracking.cjs applied: no folder, a folder that cannot be opened, and back.
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),{chromium}=require('playwright');
const web=path.resolve(process.argv[2]),shots=process.argv[3],hotfix=path.join(__dirname,'../scripts/desktop-3.0.0/hotfix');
const html=require(path.join(hotfix,'flight-tracking.cjs')).apply(fs.readFileSync(path.join(web,'index.html'),'utf8'))
 .replace('</head>','<script src="/desktop-ui.js" defer></script><link rel="stylesheet" href="/desktop-a1.css"><script defer src="/desktop-a1.js"></script></head>');
const core=require('../scripts/desktop-3.0.0/core-folders.cjs'),uiSource=fs.readFileSync(path.join(web,'desktop-ui.js'),'utf8'),ui=uiSource.includes('clearFolder')?uiSource:core.apply('web/desktop-ui.js',uiSource);
const SY={sy:{flightNo:'MU586',flightDate:'30DEC26',gate:'207',bdt:'1045',ed:'1130',crewApis:{steps:[]}}};
const GONE=[503,{error:"ENOENT: no such file or directory, scandir 'G:\\My Drive\\log'"}];
const LARGE=[503,{error:'Too many logs in the eTerm log folder (1057 MB). Choose the right folder in Settings.'}];
const board=count=>'event: board\ndata: '+JSON.stringify({rows:Array.from({length:count},(_,i)=>({bn:i+1,rowNumber:i+1,entered:i%3>0}))})+'\n\n';
async function open(browser,{folder='',answer=[200,SY],count=65}={}){
 const context=await browser.newContext({viewport:{width:1500,height:806},deviceScaleFactor:shots?2:1}),page=await context.newPage(),state={folder,answer,searches:0,pending:0,errors:[]};
 page.on('pageerror',e=>state.errors.push(e.message));
 await page.clock.install();
 await page.exposeFunction('settingsNow',()=>({logFolder:state.folder||undefined,historyFolder:state.history,version:'3.1.6',sync:{message:state.answer[1]?.error||''}}));
 await page.exposeFunction('pick',()=>{if(state.pick)state.folder=state.pick;return {logFolder:state.folder||undefined};});
 await page.exposeFunction('forget',kind=>{if(kind==='logFolder')state.folder='';else delete state.history;});
 await page.addInitScript(()=>{
  const user={uid:'t',email:'t@mu.com',providerData:[],getIdToken:async()=>'t'},auth={currentUser:user,onAuthStateChanged:f=>{setTimeout(()=>f(user));return()=>{};},onIdTokenChanged:()=>()=>{}};
  Object.defineProperty(window,'firebase',{value:{apps:[{}],auth:()=>auth},writable:false});
  window.MU_API_BASE=location.origin;window.mufcFlight={flightNo:'MU586',flightDate:'30DEC26'};window.setMufcFlight=value=>{window.mufcFlight=value;};
  window.mufcDesktop={settings:()=>window.settingsNow(),chooseFolder:()=>window.pick(),clearFolder:kind=>window.forget(kind),updateStatus:async()=>({message:''})};
 });
 await page.route('**/*',async route=>{
  const u=new URL(route.request().url());
  if(u.pathname==='/index.html')return route.fulfill({contentType:'text/html',body:html});
  if(u.pathname==='/desktop-ui.js')return route.fulfill({contentType:'text/javascript',body:ui});
  if(u.pathname==='/search'){state.searches++;if(state.answer==='hang'){state.pending++;return;}return route.fulfill({status:state.answer[0],json:state.answer[1]});}
  if(u.pathname==='/cbs-scan/live-stream')return route.fulfill({contentType:'text/event-stream',body:board(count)});
  if(/firebase/.test(u.pathname))return route.fulfill({contentType:'text/javascript',body:''});
  if(u.pathname.endsWith('-stream'))return route.fulfill({contentType:'text/event-stream',body:': ok\n\n'});
  for(const root of [hotfix,web]){const file=path.join(root,u.pathname);if(fs.existsSync(file)&&fs.statSync(file).isFile())return route.fulfill({path:file});}
  return route.fulfill({json:{rows:[],records:[]}});
 });
 await page.goto('http://client.test/index.html');
 const shown=s=>page.locator(s).isVisible();
 const off=async text=>{await page.locator('.a1-tracking-note',{hasText:text}).waitFor({timeout:5000});
  for(const s of ['.mission-head','.mission-stage','#warning-action','.loading-overlay'])assert.equal(await shown(s),false,s);
  await page.locator('.a1-boarding-row').first().waitFor();assert.equal(await shown('.topbar'),true);};
 const on=async()=>{await page.waitForFunction(()=>document.querySelector('#active-flight').textContent.includes('MU586'),null,{timeout:5000});
  assert.equal(await shown('.a1-tracking-note'),false);assert.equal(await shown('.mission-head'),true);assert.equal(await shown('.mission-stage'),true);};
 return {page,state,off,on,shot:name=>shots&&page.screenshot({path:path.join(shots,name+'.png')}),done:async()=>{assert.deepEqual(state.errors,[]);await context.close();}};
}
const CASES={
 async 'no folder: off, no reads, then chosen on the note'(b){const t=await open(b);await t.off('No eTerm log folder selected');await t.page.clock.runFor(95000);assert.equal(t.state.searches,0);await t.shot('no-folder');
  await t.page.click('.a1-tracking-note button');await t.off('No eTerm log folder selected'); // cancelled
  t.state.pick='C:\\log';await t.page.click('.a1-tracking-note button');await t.on();assert.ok(t.state.searches);await t.shot('folder-chosen');await t.done();},
 async 'no folder: chosen in Settings'(b){const t=await open(b);await t.off('No eTerm');t.state.pick='C:\\log';await t.page.click('#mufc-settings-button');await t.page.click('.mufc-settings [data-folders] button >> nth=0');await t.page.click('.mufc-settings [data-close]');await t.on();await t.done();},
 async 'folder cannot be opened: off, comes back by itself'(b){const t=await open(b,{folder:'G:\\x',answer:GONE});await t.off('cannot be opened');await t.shot('folder-unreadable');const n=t.state.searches;await t.page.clock.runFor(31000);await t.off('cannot be opened');assert.equal(t.state.searches,n+1);
  t.state.answer=[200,SY];await t.page.clock.runFor(31000);await t.on();await t.done();},
 async 'drive does not answer: off after 12 s, one read at a time'(b){const t=await open(b,{folder:'G:\\x',answer:'hang'});await t.page.waitForFunction(()=>true);while(!t.state.pending)await new Promise(r=>setTimeout(r,20));await t.page.clock.runFor(12500);await t.off('cannot be opened');await t.page.clock.runFor(150000);assert.equal(t.state.pending,2);await t.done();},
 ...Object.fromEntries([['too large',LARGE],['too large, 3.1.4 and 3.1.5',[503,{error:'Invalid string length'}]]].map(([name,answer])=>['folder '+name+': off, read once, back with another folder',async b=>{const t=await open(b,{folder:'C:\\My Drive',answer});await t.off('too many files');await t.page.clock.runFor(125000);assert.equal(t.state.searches,1);if(answer===LARGE)await t.shot('folder-too-large');
  t.state.answer=[200,SY];t.state.pick='C:\\log';await t.page.click('.a1-tracking-note button');await t.on();await t.done();}])),
 async 'Settings: Clear forgets one folder and turns tracking off'(b){const t=await open(b,{folder:'C:\\Users\\laxhm\\My Drive'});t.state.history='G:\\';await t.on();await t.page.click('#mufc-settings-button');
  const clear=t.page.locator('.mufc-settings button:visible',{hasText:/^Clear$/});assert.equal(await clear.count(),2);await t.shot('settings-clear');
  await clear.nth(1).click();await t.page.waitForFunction(()=>[...document.querySelectorAll('.mufc-settings [data-folders] button')].filter(x=>x.textContent==='Clear'&&!x.hidden).length===1);assert.equal(t.state.folder,'C:\\Users\\laxhm\\My Drive');
  await clear.first().click();await t.page.locator('.mufc-settings',{hasText:/Not selected[\s\S]*Not selected/}).waitFor();assert.equal(await clear.count(),0);await t.shot('settings-cleared');
  await t.page.click('.mufc-settings [data-close]');await t.off('No eTerm');await t.done();},
 async 'folder works, flight not in the logs: as before'(b){const t=await open(b,{folder:'C:\\log',answer:[200,{error:'No matching SY section in the selected local logs.'}]});await t.page.locator('.mission-stage').waitFor();assert.equal(await t.page.locator('.a1-tracking-note').isVisible(),false);await t.done();},
 async 'folder lost later: flight data stays'(b){const t=await open(b,{folder:'C:\\log'});await t.on();t.state.answer=GONE;const n=t.state.searches;await t.page.clock.runFor(31000);assert.ok(t.state.searches>n);await t.on();await t.done();},
 async '300 numbers fit the window without the timeline'(b){const t=await open(b,{count:308});await t.off('No eTerm');await t.page.clock.runFor(500);const bottom=await t.page.locator('.a1-boarding-row').last().evaluate(e=>e.getBoundingClientRect().bottom);assert.ok(bottom<=806,String(bottom));await t.shot('no-folder-308');await t.done();},
};
(async()=>{const browser=await chromium.launch();let failed=0;
 await Promise.all(Object.entries(CASES).map(async([name,run])=>{try{await run(browser);console.log('ok  ',name);}catch(error){failed++;console.log('FAIL',name,'\n',error.message);}}));
 await browser.close();process.exitCode=failed?1:0;})();
