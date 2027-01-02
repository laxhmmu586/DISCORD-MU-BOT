// node test/desktopSeats.electron.cjs <3.1.9 app source> <electron program> [screenshot folder]
// The Seat Request button and window of 3.1.9 in the real Electron, with the real Core files, pages and
// seatRequests.js. Only the sign-in and the other server answers are made up. On Linux run it under xvfb-run.
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),assert=require('node:assert/strict');
const sample=require('./seatMapSample');
const MONTHS=['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'],today=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Los_Angeles'}).format(new Date()),DAY=today.slice(8)+MONTHS[today.slice(5,7)-1]+today.slice(2,4);
if(process.versions.electron)shell();else main().catch(error=>{console.error(error);process.exit(1);});

// The part of main.js around the window, with the same calls.
function shell(){
 const {app,BrowserWindow,ipcMain,session,screen}=require('electron'),source=process.env.SEATS_APP,origin=process.env.SEATS_ORIGIN,load=name=>require(path.join(source,'src',name));
 app.whenReady().then(async()=>{
  const desktopSession=session.fromPartition('mufc-runtime');let window;
  const trusted=event=>{if(event.sender!==window.webContents||event.senderFrame!==window.webContents.mainFrame||new URL(event.senderFrame.url).origin!==origin)throw new Error('Untrusted desktop request.');};
  ipcMain.handle('settings:get',()=>({logFolder:'C:\\log',version:'3.1.7'}));ipcMain.handle('updates:status',()=>({message:''}));ipcMain.handle('hotfix:healthy',()=>{}); // the updater is not part of this check
  window=new BrowserWindow({frame:false,backgroundColor:'#061828',width:1500,height:900,webPreferences:{session:desktopSession,preload:path.join(source,'src/preload.js'),nodeIntegration:false,contextIsolation:true,sandbox:true}});
  load('updates/window.cjs').install(window,ipcMain,origin);
  load('seat-window.cjs').install({ipcMain,BrowserWindow,screen,session:desktopSession,trusted,main:window,origin,icon:undefined,preload:path.join(source,'src/seat-preload.js')});
  await window.loadURL(origin+'/index.html');
 });
 app.on('window-all-closed',()=>app.quit());
}

async function main(){
 const source=path.resolve(process.argv[2]),shots=process.argv[4],web=path.join(source,'web'),dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-seats-'));
 process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');
 const express=require('express'),app=express(),{desktopHtml}=require(path.join(source,'src/desktop-html.js')),seats=require('../seatRequests'),tokens=[];
 const face=color=>'data:image/png;base64,'+(color==='lake'?'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==':'');
 const people={lake:{name:'LAKE',photo:face('lake')},a2:{name:'Agent <b>02</b>',photo:''},fc:{name:'Control',photo:''}};
 const FIREBASE=`(()=>{const user={uid:'fc',email:'t@mu.com',providerData:[],getIdToken:async()=>'fc'},auth={currentUser:user,onAuthStateChanged:f=>{setTimeout(()=>f(user));return()=>{};},onIdTokenChanged:()=>()=>{}};Object.defineProperty(window,'firebase',{value:{apps:[{}],auth:()=>auth,initializeApp(){}},writable:false});sessionStorage.setItem('mufc-desktop-mode','online');sessionStorage.setItem('mufc-selected-flight',JSON.stringify({flightNo:'MU586',flightDate:'${DAY}'}));})();`;
 app.use(express.json());
 app.use((req,_res,next)=>{const token=(req.get('authorization')||'').replace('Bearer ','');if(req.path.startsWith('/seat-control'))tokens.push(token);if(people[token])req.desktopUser={uid:token,email:token+'@mu.com'};next();});
 seats.mount(app,{auth:{authenticate:async req=>({uid:req.desktopUser.uid,email:''}),isEmployee:()=>true},nameOf:user=>people[user.uid].name,photoOf:uid=>people[uid].photo});
 // The eTerm log of this computer, read by the Core's own code.
 const logs=path.join(dir,'log'),writeMap=(time,rows)=>fs.writeFileSync(path.join(logs,'T1.log'),sample(DAY,time,rows));fs.mkdirSync(logs);
 const {LogStore}=require(path.join(source,'src/log-store.js')),seatMap=require(path.join(source,'src/seat-map.js')).createSeatMap(new LogStore({logFolder:logs}));
 app.get('/desktop-seat-map',async(req,res)=>{try{res.json(await seatMap(req.query.flightNo,req.query.flightDate));}catch(error){res.status(400).json({error:error.message});}});
 app.get('/login.html',(_req,res)=>res.send('<title>Login</title>'));
 app.use((req,res,next)=>{
  if(/\/firebase\//.test(req.path)||req.path.includes('firebase/init'))return res.type('js').send('');
  if(req.path.endsWith('.html'))return res.type('html').send(desktopHtml(fs.readFileSync(path.join(web,req.path),'utf8')).replace(/<head\b[^>]*>/i,head=>head+(req.path==='/index.html'?'<script>'+FIREBASE+'</script>':'')));
  if(req.path.endsWith('-stream'))return res.type('text/event-stream').send(': ok\n\n');
  next();
 });
 app.use(express.static(web));app.use((_req,res)=>res.json({rows:[],records:[]}));
 const server=app.listen(0,'127.0.0.1');await new Promise(done=>server.once('listening',done));
 const origin='http://127.0.0.1:'+server.address().port,call=async(who,url,body)=>{const r=await fetch(origin+url,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+who,'Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})}),data=await r.json();assert.equal(r.status,200,JSON.stringify(data));return data;};
 const ask=(who,bn,from,request,tag='')=>call(who,'/seat-requests',{id:require('node:crypto').randomUUID(),flight:'MU586',date:today,bn,from,request,tag});
 await ask('lake','128','40C','61F','PLATINUM');await ask('lake','51','16A','7D');const words=await ask('a2','76','43A','8L');require('../reportSqlite').local().db.prepare("UPDATE seat_requests SET seat_to='',wish='Window, near the wing if possible please' WHERE id=?").run(words.id); // a request in words from before 1.1.4
 await ask('a2','203','38K','32J','PAY');
 const electron=await require('playwright')._electron.launch({executablePath:path.resolve(process.argv[3]),args:['--no-sandbox',__filename],env:{...process.env,SEATS_APP:source,SEATS_ORIGIN:origin}});
 try{
  const home=await electron.firstWindow(),errors=[];home.on('pageerror',e=>errors.push(e.message));
  const shot=(page,name)=>shots&&page.screenshot({path:path.join(shots,name+'.png')});
  const button=home.locator('#mufc-seat-button');await button.locator('b',{hasText:'4'}).waitFor();
  assert.equal(await home.evaluate(()=>document.querySelector('#mufc-seat-button').nextElementSibling.id),'mufc-settings-button');await shot(home,'button');
  // A window of its own, one at a time; the main window stays where it is.
  const [page]=await Promise.all([electron.waitForEvent('window'),button.click()]);page.on('pageerror',e=>errors.push(e.message));
  await page.locator('#list button').nth(3).waitFor();assert.match(home.url(),/index\.html$/);
  await home.evaluate(f=>window.mufcDesktop.openSeatRequests(f),{flightNo:'MU586',flightDate:DAY});assert.equal(electron.windows().length,2);
  const size=()=>electron.evaluate(({BrowserWindow})=>BrowserWindow.getAllWindows().find(w=>w.getTitle().includes('Seat')).getSize());
  assert.equal(await electron.evaluate(({BrowserWindow})=>BrowserWindow.getAllWindows().map(w=>w.isAlwaysOnTop()).filter(Boolean).length),1,'only the seat window stays in front');assert.equal(await button.locator('span').innerText(),'Seat Request');assert.equal(await page.locator('h1').innerText(),'Seat Request');
  const small=await size(),text=s=>page.locator(s).innerText();
  assert.equal(await text('#flight'),'MU586 / '+DAY);assert.match(await text('#detail'),/BN 128[\s\S]*Platinum[\s\S]*LAKE[\s\S]*40C[\s\S]*61F/);assert.equal(await page.inputValue('#seat'),'61F');
  assert.equal(await page.locator('#list img').count(),0);assert.equal(await page.locator('#detail .by img').count(),1);assert.ok(tokens.includes('fc'));await shot(page,'requests');
  // Four seats in one request.
  await ask('lake','400','45A'.replace('45','44'),'31DFGH');const party='#list button:has-text("BN 400")';await page.locator(party).waitFor({timeout:9000});await page.click(party);assert.match(await text('#detail'),/Requested seats\s*31DFGH/);
  await page.fill('#seat','31fd');assert.equal(await text('.offer'),'Offer 31DF');assert.equal(await page.isDisabled('.yes'),true);await page.fill('#seat','31DFGH');assert.equal(await page.isDisabled('.yes'),false);await shot(page,'party');
  await page.click('.no');await page.locator(party).waitFor({state:'detached'});await page.click('#list button:has-text("BN 128")');
  // What someone types stays while the list is read again, and comes back after looking at another request.
  await page.fill('#seat','62g');await ask('lake','300','44A','8A');await page.locator('#list button',{hasText:'BN 300'}).waitFor({timeout:9000});assert.equal(await page.inputValue('#seat'),'62g');
  await page.click('#list button:has-text("BN 076")');assert.equal(await page.inputValue('#seat'),'');await shot(page,'request-in-words');
  assert.match(await text('#detail'),/Agent <b>02<\/b>/); // text, never HTML
  assert.equal(await page.isDisabled('.offer'),true);await page.click('.yes');assert.match(await text('#note'),/Enter the seat to give/);
  await page.fill('#seat','32J');await page.click('.yes');await page.locator('#note',{hasText:'BN 203 is also waiting for seat 32J'}).waitFor();await shot(page,'refused');
  await page.click('#list button:has-text("BN 128")');assert.equal(await page.inputValue('#seat'),'62g');
  // Another seat than the one asked for is offered: withdrawn once, then accepted in the app.
  assert.equal(await page.isDisabled('.yes'),true);assert.equal(await text('.offer'),'Offer 62G');await shot(page,'offer');
  const first='#list button:has-text("BN 128")',offered=()=>call('lake','/seat-requests/mine').then(d=>d.rows.find(x=>x.bn==='128'));
  await page.click('.offer');await page.locator('.answer',{hasText:'Waiting for LAKE to answer'}).waitFor();assert.match(await text(first),/Offered[\s\S]*62G|62G[\s\S]*Offered/);assert.equal(await page.locator('.yes').count(),0);await shot(page,'offered');
  await page.click('.offer');await page.locator('.yes').waitFor();assert.equal(await page.inputValue('#seat'),'61F');assert.equal(await page.isDisabled('.yes'),false);assert.equal(await page.isDisabled('#detail .offer'),true);
  await page.fill('#seat','62g');await page.press('#seat','Enter');await page.locator('.answer').waitFor();
  const now=await offered();await call('lake','/seat-requests/'+now.id+'/offer',{accept:true,offerId:now.offerId});
  await page.locator(first).waitFor({state:'detached',timeout:9000}); // accepted: only in Records
  await page.click('#list button:has-text("BN 051")');await page.click('.no');await page.locator('#list button:has-text("BN 051")').waitFor({state:'detached'});assert.equal(await text('#count'),'3');
  const report=(await call('fc','/seat-request-report?from='+today+'&to='+today)).rows,of=bn=>{const r=report.find(x=>x.bn===bn);return [r.status,r.seat,r.closedBy];};
  assert.deepEqual(of('128'),['approved','62G','Control']);assert.deepEqual(of('051'),['rejected','','Control']);
  // Seat Control.
  await page.click('#tab-control');await page.locator('[data-seat="74A"]').waitFor();assert.equal(await page.locator('[data-seat]').count(),316);assert.equal(await text('#open-count'),'30 requestable');
  const large=await size();assert.ok(large[0]>=small[0]&&large[1]>=small[1]);
  const state=seat=>page.locator(`[data-seat="${seat}"]`).getAttribute('class'),server_=async()=>new Set((await call('fc','/seat-control?flight=MU586&date='+today)).map.open);
  assert.equal(await state('1A'),'closed');assert.equal(await state('8A'),'asked');assert.equal(await page.getAttribute('[data-seat="61F"]','data-eterm'),'locked','a seat that can be requested is a yellow lock');assert.equal(await page.locator('#control .open').count(),0);await shot(page,'seat-control');
  // The eTerm seat map: nothing before the first SE, then each new one; the seats stay open or closed as they were.
  assert.match(await text('#eterm'),/No local \.log files/);writeMap('06:06:39');await page.locator('#eterm',{hasText:'SE 06:06'}).waitFor({timeout:9000});
  const eterm=seat=>page.locator(`[data-seat="${seat}"]`).getAttribute('data-eterm');
  assert.deepEqual(await Promise.all(['6A','7A','2A','31D','61F','8A','62G'].map(eterm)),['checked','assigned','locked','locked','checked',null,'checked']);assert.equal(await state('61F'),'closed');assert.match(await page.getAttribute('[data-seat="8A"]','title'),/Requested for BN 300 by LAKE · eTerm: /);await shot(page,'eterm');
  writeMap('07:10:00',{6:'*'});await page.locator('#eterm',{hasText:'SE 07:10'}).waitFor({timeout:9000});assert.equal(await eterm('6A'),'locked');assert.equal(await eterm('62G'),'checked','a seat given to a passenger is a person');assert.match(await page.getAttribute('[data-seat="62G"]','title'),/Given to BN 128/);
  // The main window sends the taken seats to the server, and the app no longer offers them; the settings stay.
  const inApp=async()=>new Set((await call('lake','/seat-requests?flight=MU586&date='+today)).open);
  for(let i=0;i<40&&!(await inApp()).has('6A');i++)await page.waitForTimeout(500);
  let app_=await inApp();assert.deepEqual(['61F','7A','6A','2A'].map(seat=>app_.has(seat)),[false,false,true,true]);assert.ok((await server_()).has('61F'));
  await page.click('[data-seat="61F"]');assert.ok((await server_()).has('61F'),'a taken seat is not clicked open or closed');
  writeMap('07:20:00',Object.fromEntries(seats.CABINS.flatMap(cabin=>cabin.rows).map(([row])=>[row,'*'])));await page.locator('#eterm',{hasText:'SE 07:20'}).waitFor({timeout:9000});for(let i=0;i<40&&!(await inApp()).has('61F');i++)await page.waitForTimeout(500);
  const box=await page.evaluate(()=>{const m=document.querySelector('#map').getBoundingClientRect(),s=document.querySelector('#stage').getBoundingClientRect();return [m.right<=s.right+1,m.bottom<=s.bottom+1];});assert.deepEqual(box,[true,true]);
  const settled=async()=>{await page.waitForTimeout(400);return server_();};
  await page.click('[data-seat="1A"]');await page.click('[data-seat="6A"]');await page.click('[data-row="33"]');let open=await settled();
  assert.ok(open.has('1A')&&!open.has('6A')&&open.has('33A')&&open.has('33L'));assert.equal(await eterm('33D'),'locked');
  await page.click('[data-row="33"]');open=await settled();assert.ok(!open.has('33A'));
  await page.click('[data-row="62"]');open=await settled();assert.ok(open.has('62A')&&!open.has('62G'),'a given seat stays closed');
  await page.click('[data-all="close-all"]');open=await settled();assert.equal(open.size,0);assert.equal(await text('#open-count'),'0 requestable');
  await page.click('[data-all="reset"]');open=await settled();assert.equal(open.size,32);assert.equal(await state('1A'),'closed');
  // Marks are dragged from the bar onto a seat or a row number, from seat to seat, and off the map.
  const middle=async s=>{const b=await page.locator(s).boundingBox();return [b.x+b.width/2,b.y+b.height/2];},marks=async()=>(await call('fc','/seat-control?flight=MU586&date='+today)).map.marks;
  const drag=async(from,to)=>{await page.mouse.move(...await middle(from));await page.mouse.down();const at=Array.isArray(to)?to:await middle(to);await page.mouse.move(at[0]-8,at[1]-8);await page.mouse.move(...at);await page.mouse.up();await settled();};
  await drag('[data-mark="crew"]','[data-row="74"]');await drag('[data-mark="lock"]','[data-seat="6A"]');await drag('[data-mark="broken"]','[data-seat="38K"]');
  assert.deepEqual(await marks(),{'74A':'crew','74C':'crew','6A':'lock','38K':'broken'});assert.equal(await text('[data-seat="74A"]'),'CREW');assert.deepEqual(await Promise.all(['74A','6A','38K'].map(state)),['crew','lock','broken']);assert.equal(await text('#open-count'),'30 requestable','a locked seat stays open in the app');await shot(page,'marks');
  // The crew seats become the default of every flight.
  assert.equal(await text('[data-all="crew-default"]'),'Set crew default');await page.click('[data-all="crew-default"]');await page.locator('[data-all="crew-default"]:disabled',{hasText:'Crew default ✓'}).waitFor();await shot(page,'crew-default');
  assert.deepEqual((await call('fc','/seat-control?flight=MU9586&date='+today)).map.marks,{'74A':'crew','74C':'crew'});
  await page.click('[data-seat="6A"]');assert.ok(!(await settled()).has('6A'),'a click closes a locked seat');await page.click('[data-seat="38K"]');assert.ok(!(await settled()).has('38K'),'a click does not open a broken seat');
  // A mark lies over eTerm: no later SE changes it, only the person who takes it off (LAKE).
  writeMap('08:20:00',{6:'.',38:'.'});await page.locator('#eterm',{hasText:'SE 08:20'}).waitFor({timeout:9000});assert.deepEqual(await Promise.all(['6A','38K'].map(state)),['lock','broken']);assert.deepEqual(await Promise.all(['6A','38K','6D'].map(eterm)),[null,null,'checked']);
  await drag('[data-mark="lock"]','[data-seat="8A"]');await drag('[data-mark="lock"]','[data-seat="62G"]');assert.equal(Object.keys(await marks()).length,4,'not on a requested or given seat');
  await drag('[data-seat="6A"]','[data-seat="7A"]');await drag('[data-seat="38K"]',await middle('footer'));assert.deepEqual(await marks(),{'74A':'crew','74C':'crew','7A':'lock'});assert.equal(await state('6A'),'closed');assert.equal(await eterm('6A'),'checked','without the mark eTerm shows again');
  // A lock of eTerm is taken off like one's own, and a later SE does not bring it back (LAKE).
  assert.equal(await eterm('2A'),'locked');await drag('[data-seat="2A"]',await middle('footer'));assert.equal(await eterm('2A'),null);writeMap('08:40:00');await page.locator('#eterm',{hasText:'SE 08:40'}).waitFor({timeout:9000});assert.equal(await eterm('2A'),null);assert.equal(await state('2A'),'closed');
  await drag('[data-seat="32B"]',await middle('footer'));assert.ok(!(await server_()).has('32B'),'a default seat without its lock cannot be requested');assert.notEqual(await eterm('32B'),'locked');
  await page.click('[data-seat="8A"]');assert.match(await text('#detail'),/BN 300/);assert.deepEqual(await size(),small);
  for(const bn of ['300','076','203']){await page.click(`#list button:has-text("BN ${bn}")`);await page.click('.no');await page.locator(`#list button:has-text("BN ${bn}")`).waitFor({state:'detached'});}
  await page.locator('#detail',{hasText:'No requests waiting'}).waitFor();await shot(page,'empty');await home.locator('#mufc-seat-button b').waitFor({state:'hidden',timeout:12000});
  // Records, also from S-REQ before FORM in the navigation of the main window.
  assert.deepEqual(await home.evaluate(()=>[...document.querySelector('.desktop-primary-nav').children].map(x=>x.textContent)),['REPORT','LBS','DA','NOTES','S-REQ','FORM']);
  await home.click('#mufc-seat-records');await page.locator('[data-record]').nth(5).waitFor();assert.equal(electron.windows().length,2);
  const line=bn=>page.locator('[data-record]',{hasText:bn});assert.match((await line('128').innerText()).replace(/\s+/g,' '),/MU586 \/ \w+ 128 ?Platinum 40C 61F 62G accepted Control, .* 62G Approved LAKE .* Control /);assert.match((await line('051').innerText()).replace(/\s+/g,' '),/16A 7D – – Rejected/);
  await shot(page,'records');await page.click('[data-kind="approved"]');assert.equal(await page.locator('[data-record]').count(),1);await page.click('[data-kind="all"]');
  await page.fill('#find','203');assert.equal(await page.locator('[data-record]').count(),1);await page.fill('#find','');
  await page.fill('#from','2026-01-01');await page.fill('#to','2026-01-02');await page.locator('#sheet',{hasText:'No seat requests found'}).waitFor();
  // Another flight of the main window, then sign-out closes the window.
  await home.evaluate(f=>window.mufcDesktop.openSeatRequests(f),{flightNo:'MU578',flightDate:DAY});await page.locator('#flight',{hasText:'MU578'}).waitFor();await page.click('#tab-control');await page.locator('[data-seat="74A"]').waitFor();await page.click('[data-seat="1A"]');await page.waitForTimeout(400);assert.ok((await call('fc','/seat-control?flight=MU578&date='+today)).map.open.includes('1A'));assert.ok(!(await server_()).has('1A'),'each flight has its own seats');
  const closed=page.waitForEvent('close');await home.evaluate(()=>{location.href='/login.html';}).catch(()=>{});await closed;assert.deepEqual(errors,[]);
  console.log('Seat Request window: all checks passed');
 }finally{await electron.close().catch(()=>{});server.closeAllConnections();server.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});}
}
