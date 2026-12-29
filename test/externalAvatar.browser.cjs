// An @mu.com login opens Profile from the account menu and changes only its photo.
const assert=require('node:assert/strict'),express=require('express'),Database=require('better-sqlite3'),sharp=require('sharp'),fs=require('node:fs');
const {chromium}=require(process.env.PLAYWRIGHT_MODULE||'playwright');
(async()=>{
 const db=new Database(':memory:'),app=express();app.use(express.json({limit:'3mb'}));
 const employees={...require('../has/server/employees').createEmployeeStore(db,{seed:[]}),db};
 const user={uid:'mu',email:'sample@mu.com',provider:'password'},authenticate=async()=>user,profiles=require('../has/server/employeeProfiles').registerProfiles(app,{employees,authenticate});
 require('../has/server/workspacePagePermissions').registerWorkspacePagePermissions(app,{employees,profiles,authenticate});
 app.use(require('../has/static').withShared('public/public'));const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 const base='http://127.0.0.1:'+server.address().port,browser=await chromium.launch({channel:process.env.BROWSER_CHANNEL||'msedge',headless:true});
 const buffer=await sharp({create:{width:900,height:700,channels:3,background:'#e08a2c'}}).png().toBuffer();
 try{
  const page=await browser.newPage({viewport:{width:1440,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.route('https://www.gstatic.com/**',r=>r.fulfill({body:''}));await page.route('**/__/firebase/init.js',r=>r.fulfill({body:''}));
  await page.addInitScript(({base,user})=>{window.MU_API_BASE=base;const u={...user,providerData:[],getIdToken:async()=>user.uid};window.firebase={apps:[{}],auth:()=>({currentUser:u,onAuthStateChanged:fn=>{setTimeout(()=>fn(u),0);return()=>{};}})};},{base,user});
  fs.mkdirSync('output/external-avatar',{recursive:true});
  await page.goto(base+'/schedule.html');await page.locator('.login-button').click();await page.getByRole('button',{name:'PROFILE',exact:true}).waitFor();
  await page.goto(base+'/profile.html');await page.locator('#profile-content').waitFor({state:'visible'});
  assert.equal(await page.locator('#profile-full-name').textContent(),'sample@mu.com');assert.equal(await page.locator('.profile-dashboard').isVisible(),false);
  await page.locator('#avatar-file').setInputFiles({name:'photo.png',mimeType:'image/png',buffer});await page.getByRole('button',{name:'Use photo',exact:true}).click();
  await page.locator('#profile-edit-dialog').waitFor({state:'visible'});assert.equal(await page.locator('#nickname').isVisible(),false);await page.screenshot({path:'output/external-avatar/save.png'});
  await page.locator('#save-profile').click();await page.locator('#profile-status').filter({hasText:'Profile saved'}).waitFor();
  const saved=profiles.status(user).account.avatar;assert.match(saved,/^data:image\/jpeg/);assert.equal(await page.locator('.flight-user-avatar img').getAttribute('src'),saved);
  for(const width of [1440,390]){await page.setViewportSize({width,height:900});await page.waitForTimeout(600);await page.screenshot({path:'output/external-avatar/profile-'+width+'.png'});assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1));}
  await page.setViewportSize({width:1440,height:900});await page.goto(base+'/schedule.html');await page.locator('.flight-user-avatar img').waitFor();
  await page.goto(base+'/profile.html');await page.locator('#profile-avatar').waitFor({state:'visible'});assert.equal(await page.locator('a.home-brand').getAttribute('href'),'/flights.html');
  await page.locator('#edit-profile').click();await page.locator('#remove-avatar').click();await page.locator('#save-profile').click();await page.locator('#profile-status').filter({hasText:'Profile saved'}).waitFor();assert.equal(profiles.status(user).account.avatar,'');
  assert.deepEqual(errors,[]);console.log('PASS: @mu.com login opens Profile, crops, saves, sees and removes its own photo; no employee sections.');
 }finally{await browser.close();server.closeAllConnections();server.close();db.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
