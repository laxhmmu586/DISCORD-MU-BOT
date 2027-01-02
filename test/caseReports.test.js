const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const id='0f8fad5b-d9cb-469f-a165-70867728950e';
test('Case: reading needs the app or an approved device, filling in only a sign-in',()=>{
 const {privateApi,employeeAppApi}=require('../desktopProtection');
 assert.equal(privateApi('/case-report'),true);assert.equal(employeeAppApi('/case-report','GET'),true);assert.equal(employeeAppApi('/case-report','POST'),false);
 assert.equal(privateApi('/case-submissions'),false);
 assert.equal(privateApi('/case-report/attachment/x/0'),true);assert.equal(employeeAppApi('/case-report/attachment/x/0','GET'),true);assert.equal(employeeAppApi('/case-report/attachment/x/0/y','GET'),false);
 assert.match(fs.readFileSync(path.join(__dirname,'..','index.js'),'utf8'),/require\('\.\/caseReports'\)\.mount\(app/);
});
test('Case: the App Store review account cannot read the texts',()=>{
 const {mask,ALL_WORDS}=require('../reviewAccount');
 assert.doesNotMatch(JSON.stringify(mask({rows:[{caseText:'Sample fainted at gate',recordText:'1. TESTING/SAMPLE'}]},ALL_WORDS)),/fainted|TESTING/);
});
test('Case: the day is that of Los Angeles',()=>{
 const Database=require('better-sqlite3'),{createStore}=require('../caseReports'),db=new Database(':memory:');
 const store=createStore(db,os.tmpdir(),()=>new Date('2027-01-02T05:00:00Z'));store.put({id,caseText:'x'},{uid:'a',email:'a@example.com'});
 assert.equal(store.query({from:'2027-01-01',to:'2027-01-01'}).length,1);assert.equal(store.query({from:'2027-01-02',to:'2027-01-02'}).length,0);db.close();
});
test('Cases are saved once, with or without a record, and listed',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-case-'));process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');delete process.env.CASE_FILES_DIR;
 const express=require('express'),app=express();app.use(express.json());
 app.use((req,_res,next)=>{if(req.get('X-Test-Device')==='yes')req.desktopUser={uid:'reader'};if(req.get('X-Test-Review'))req.reviewAccount=true;next();});
 const auth={authenticate:async req=>{const who=req.get('X-Test-User');if(!who)throw Error('no');return {uid:who,email:who+'@example.com'};},isEmployee:user=>user.uid!=='stranger'};
 require('../caseReports').mount(app,{auth,nameOf:user=>user.uid==='staff'?'LAKE':''});
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{server.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});});
 const base='http://127.0.0.1:'+server.address().port;
 const send=(body,user='staff')=>fetch(base+'/case-submissions',{method:'POST',headers:{'Content-Type':'application/json',...(user?{'X-Test-User':user}:{})},body:JSON.stringify(body)}).then(r=>r.status);
 const list=(query,device='yes')=>fetch(base+'/case-report'+query,{headers:{'X-Test-Device':device}});
 const jpeg=Buffer.from([0xff,0xd8,0xff,0xe0,1,2]).toString('base64'),pdf=Buffer.from('%PDF-1.7 x').toString('base64');
 const form={id,caseText:'旅客在登机口晕倒\n\nParamedics came at 10:40. Card 4111111111111111'};
 assert.equal(await send(form,null),401);assert.equal(await send(form,'stranger'),403);
 for(const bad of [{id:'x'},{caseText:' \n'},{caseText:undefined},{caseText:'A'.repeat(8001)},{recordText:'A'.repeat(8001)},{attachments:'x'},{attachments:[{contentBase64:Buffer.from('<svg>').toString('base64')}]},{attachments:Array(7).fill({contentBase64:jpeg})}])assert.equal(await send({...form,...bad}),400,JSON.stringify(bad).slice(0,60));
 assert.equal(await send(form),201);assert.equal(await send(form),201,'sent again');
 assert.equal(await send({id:id.replace('0f','1f'),caseText:'Second',recordText:'  1. TESTING/SAMPLE\nFOP:CC/CA/4111111111111111/1230',attachments:[{contentBase64:jpeg},{name:'../medical report.pdf',contentBase64:pdf}]},'other'),201);
 const all='?from=2020-01-01&to=2099-01-01',{rows}=await (await list(all)).json();
 assert.equal(rows.length,2);
 const first=rows.find(row=>row.key===id),second=rows.find(row=>row.key!==id);
 assert.equal(first.caseText,'旅客在登机口晕倒\n\nParamedics came at 10:40. Card 4111XXXXXXXX1111');assert.equal(first.recordText,'');assert.equal(first.submittedBy,'LAKE');
 assert.equal(second.recordText,'  1. TESTING/SAMPLE\nFOP:CC/CA/4111XXXXXXXX1111/1230');assert.equal(second.submittedBy,'other@example.com');
 assert.deepEqual(first.attachments,[]);assert.deepEqual(second.attachments,[{name:'Photo',type:'image/jpeg'},{name:'.. medical report.pdf',type:'application/pdf'}]);
 const file=(at,headers={'X-Test-Device':'yes'})=>fetch(base+'/case-report/attachment/'+at,{headers});
 const answer=await file(second.key+'/1');assert.equal(answer.headers.get('content-type'),'application/pdf');assert.equal(Buffer.from(await answer.arrayBuffer()).toString('base64'),pdf);
 assert.equal((await file(second.key+'/2')).status,404);assert.equal((await file('..%2Freports.db/0')).status,404);assert.equal((await file(second.key+'/0',{})).status,401);
 assert.equal((await file(second.key+'/0',{'X-Test-Device':'yes','X-Test-Review':'1'})).status,404);
 assert.equal((await list(all,'no')).status,401);assert.equal((await list('')).status,400);
});
