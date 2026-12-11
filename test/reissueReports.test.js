const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
test('API mounts the Reissue Report and Desktop protection covers its read routes',()=>{
 assert.match(fs.readFileSync(path.join(__dirname,'..','index.js'),'utf8'),/require\('\.\/reissueReports'\)\.mount\(app\)/);
 const {privateApi}=require('../desktopProtection');
 for(const p of ['/reissue-report','/reissue-report/remark','/reissue-report/sync'])assert.equal(privateApi(p),true,p);
 assert.equal(privateApi('/reissue-submit'),false,'LakeTerm submits without a desktop grant');
});
test('Reissue rows can be submitted, read, remarked, synced and are validated',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-reissue-test-'));process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');
 const express=require('express'),app=express();app.use(express.json());
 app.use((req,_res,next)=>{if(req.get('X-Test-Employee')==='yes')req.desktopUser={uid:'test'};next();});
 require('../reissueReports').mount(app);
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{server.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});});
 const origin='http://127.0.0.1:'+server.address().port;
 const call=async(endpoint,body,employee=false)=>{const r=await fetch(origin+endpoint,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',...(employee?{'X-Test-Employee':'yes'}:{})},...(body?{body:JSON.stringify(body)}:{})});assert.match(r.headers.get('content-type')||'',/json/);return {status:r.status,data:await r.json()};};
 const row={date:'2026-12-06',passenger:'TEST/AUTO',oldTicket:'7811111111111',newTicket:'7812222222222'};
 let result=await call('/reissue-submit',{rows:[row]});assert.equal(result.status,200,JSON.stringify(result.data));assert.equal(result.data.saved,true);
 result=await call('/reissue-report',null,true);assert.equal(result.status,200);assert.equal(result.data.rows.length,1);
 const key=result.data.rows[0].key;
 assert.equal((await call('/reissue-report/remark',{key,remark:'Kept'},true)).status,200);
 await call('/reissue-submit',{rows:[row]});assert.equal((await call('/reissue-report',null,true)).data.rows[0].remark,'Kept');
 assert.equal((await call('/reissue-submit',{rows:[{...row,newTicket:'BAD'}]})).status,400);
 assert.equal((await call('/reissue-report/sync',{rows:[{...row,oldTicket:'7813333333333',newTicket:'7814444444444'}]},true)).status,200);
 assert.equal((await call('/reissue-report',null,true)).data.rows.length,2);
});
test('Reissue accepts child/infant name suffixes with brackets and dots',async t=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'mufc-reissue-names-'));process.env.REPORT_SQLITE_PATH=path.join(dir,'reports.db');
 for(const k of Object.keys(require.cache))if(/reportSqlite|reissue(Reports|RecordEditing)/.test(k))delete require.cache[k];
 const express=require('express'),app=express();app.use(express.json());require('../reissueReports').mount(app);
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 t.after(()=>{server.close();try{require('../reportSqlite').local().db.close();}catch{}fs.rmSync(dir,{recursive:true,force:true});});
 const submit=async row=>(await fetch('http://127.0.0.1:'+server.address().port+'/reissue-submit',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({rows:[row]})})).status;
 const base={date:'2026-12-11',oldTicket:'7819488620107',newTicket:'7812415146160'};
 assert.equal(await submit({...base,passenger:'JIN/ALLISON CHD (CHILD)'}),200);
 assert.equal(await submit({...base,oldTicket:'7819488620108',passenger:'LI/MING MR.'}),200);
 assert.equal(await submit({...base,oldTicket:'7819488620109',passenger:'NO SLASH NAME'}),400);
 assert.equal(await submit({...base,oldTicket:'7819488620110',passenger:'JIN/<SCRIPT>'}),400);
});
