const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const id='0f8fad5b-d9cb-469f-a165-70867728950e';
const jpeg=Buffer.from([0xff,0xd8,0xff,0xe0,1,2,3]).toString('base64');
const form={id,date:'2026-12-29',flightNo:'mu586',passenger:'Testing/Sample',reason:'No valid visa',ticketNumber:'781-1234567890',passportNumber:'E12345678',nationality:'CHN',birthDate:'1990-01-02',passportExpiry:'2030-01-02',remark:'',recordText:'\n  1. TESTING/SAMPLE      BN001  10A  \r\nPSPT-E12345678/CHN\n',ticketText:'ETKD:TN/7811234567890\nFOP:CC/CA/4111111111111111/1230',photos:[{contentBase64:jpeg}]};
test('Refuse: reading needs an approved device, filling in only a sign-in',()=>{
 assert.match(fs.readFileSync(path.join(__dirname,'..','index.js'),'utf8'),/require\('\.\/refuseReports'\)\.mount\(app\)/);
 assert.match(fs.readFileSync(path.join(__dirname,'..','index.js'),'utf8'),/\['\/refuse-submissions', '\/refuse-report\/photos'\], express\.json\(\{limit:'170mb',verify:desktopProtection\.captureBody\}\)/);
 const {privateApi}=require('../desktopProtection');
 for(const p of ['/refuse-report','/refuse-report/remark','/refuse-report/photos','/refuse-report/photo/x/0'])assert.equal(privateApi(p),true,p);
 assert.equal(privateApi('/refuse-submissions'),false);
});
test('Refuse: card numbers in the text are hidden, ticket numbers stay',()=>{
 const {hideCards}=require('../refuseReports');
 for(const [from,to] of [
  ['CC2/CA/5555555555554444/1230/ABC123','CC2/CA/5555XXXXXXXX4444/1230/ABC123'],
  ['CA5555555555554444','CA5555XXXXXXXX4444'],['555555555555444O/1230','5555XXXXXXXX444O/1230'],
  ['AX 378282246310005','AX 3782XXXXXXX0005'],['5555 5555 5555 4444','5555 XXXX XXXX 4444'],['55555555 55554444','5555XXXX XXXX4444'],
  ['FOP:CC/CA/5555555555\n|    554444/1230','FOP:CC/CA/5555XXXXXX\n|    XX4444/1230'],
 ])assert.equal(hideCards(from),to);
 for(const same of ['TKNE/7811234567890/1','TN/7811234567890 BSP-I','781-1234567890 LAX 01JAN6 05500000','4111XXXXXXXX1111','BAGTAG/3781000001/PVG','PSPT-E12345678/CHN/01JAN90','BAG 3781000001\n    3781000002','CTCM 8613800000000','NPA LAX10001 AGT10002/01JAN0900'])assert.equal(hideCards(same),same);
});
test('Refuse: the App Store review account cannot read the texts',()=>{
 const {mask,ALL_WORDS}=require('../reviewAccount'),out=JSON.stringify(mask({rows:[{recordText:'1. TESTING/SAMPLE BN001\nE12345678',ticketText:'TESTING/SAMPLE 7811234567890'}]},ALL_WORDS));
 assert.doesNotMatch(out,/TESTING|SAMPLE|E12345678|1234567890/);
});
test('Refuse forms are saved once, validated, listed and remarked',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-refuse-'));process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');delete process.env.REFUSE_PHOTOS_DIR;
 const express=require('express'),app=express();app.use(express.json());
 app.use((req,_res,next)=>{if(req.get('X-Test-Device')==='yes')req.desktopUser={uid:'reader'};next();});
 const auth={authenticate:async req=>{const who=req.get('X-Test-User');if(!who)throw Error('no');return {uid:who,email:who+'@example.com'};},isEmployee:user=>user.uid!=='stranger'};
 require('../refuseReports').mount(app,{auth});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{server.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});});
 const call=(url,{body,user,device}={})=>fetch('http://127.0.0.1:'+server.address().port+url,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',...(user?{'X-Test-User':user}:{}),...(device?{'X-Test-Device':'yes'}:{})},...(body?{body:JSON.stringify(body)}:{})});
 const send=(body,user='staff')=>call('/refuse-submissions',{body,user}).then(r=>r.status);
 assert.equal(await send(form,null),401);
 assert.equal(await send(form,'stranger'),403);
 for(const bad of [{id:'../x'},{date:'2026-02-30'},{flightNo:'CA123'},{passenger:''},{reason:''},{ticketNumber:'123'},{recordText:' \n '},{ticketText:''},{ticketText:'A'.repeat(8001)},{passportExpiry:'soon'},{photos:[{contentBase64:Buffer.from('<svg>').toString('base64')}]},{photos:Array(7).fill({contentBase64:jpeg})}])
  assert.equal(await send({...form,...bad}),400,JSON.stringify(bad));
 assert.equal(await send(form),201);assert.equal(await send(form),201,'sent again');
 assert.equal((await call('/refuse-report',{user:'staff'})).status,401);
 const rows=async query=>(await (await call('/refuse-report'+query,{device:true})).json()).rows;
 const [row,...more]=await rows('?from=2026-12-29&to=2026-12-29&flight=MU586');assert.equal(more.length,0);
 assert.equal(row.passenger,'TESTING/SAMPLE');assert.equal(row.ticketNumber,'7811234567890');assert.equal(row.photos,1);
 assert.equal(row.recordText,'  1. TESTING/SAMPLE      BN001  10A\nPSPT-E12345678/CHN');assert.equal(row.ticketText,'ETKD:TN/7811234567890\nFOP:CC/CA/4111XXXXXXXX1111/1230');assert.equal(row.submittedBy,'staff@example.com');
 assert.equal((await rows('?flight=MU583')).length,0);assert.equal((await rows('?from=2026-12-30')).length,0);
 assert.equal((await call('/refuse-report/remark',{body:{key:id,remark:'Rebooked'},device:true})).status,200);
 assert.equal((await rows(''))[0].remark,'Rebooked');
 const photo=await call(`/refuse-report/photo/${id}/0`,{device:true});assert.equal(photo.headers.get('content-type'),'image/jpeg');
 assert.equal(Buffer.from(await photo.arrayBuffer()).toString('base64'),jpeg);
 assert.equal((await call(`/refuse-report/photo/${id}/0`)).status,401);
 const add=(photos,options={device:true},key=id)=>call('/refuse-report/photos',{body:{key,photos},...options});
 assert.equal((await add([{contentBase64:jpeg}],{user:'staff'})).status,401);
 assert.equal((await add([])).status,400);assert.equal((await add([{contentBase64:jpeg}],{device:true},'nope')).status,404);
 assert.deepEqual(await (await add(Array(4).fill({contentBase64:jpeg}))).json(),{saved:true,photos:5});
 assert.equal((await call(`/refuse-report/photo/${id}/4`,{device:true})).status,200);
 assert.equal((await add(Array(6).fill({contentBase64:jpeg}))).status,400,'10 at most');
 assert.equal((await rows(''))[0].photos,5);
 for(const url of [`/refuse-report/photo/${id}/5`,`/refuse-report/photo/..%2Freports.db/0`])assert.equal((await call(url,{device:true})).status,404);
});
