'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const express=require('express');
const {mountNotesBook}=require('../notesBook');
const {privateApi}=require('../desktopProtection');

const notebook=(title='Flight Control')=>({version:1,updatedAt:'',sections:[{id:'s1',title,pages:[{id:'p1',title:'EDIT FLIGHT',body:'FU MU586',marks:[{id:'m1',start:0,end:2,type:'color',value:'#ff0000'}]}]}]});

async function serve(){
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'notes-')),file=path.join(dir,'notes-book.json');
 const app=express();app.use(express.json({limit:'5mb'}));
 app.use((req,_res,next)=>{const email=req.get('x-test-user');if(email)req.desktopUser={uid:'u',email};next();});
 mountNotesBook(app,{file});
 const server=await new Promise(resolve=>{const s=app.listen(0,'127.0.0.1',()=>resolve(s));});
 const base='http://127.0.0.1:'+server.address().port;
 const call=async(method,user,body)=>{const r=await fetch(base+'/notes-book',{method,headers:{'Content-Type':'application/json',...(user?{'x-test-user':user}:{})},body:body&&JSON.stringify(body)});return {status:r.status,data:await r.json()};};
 return {server,file,call};
}

test('notes-book is behind the approved-desktop guard',()=>{assert.equal(privateApi('/notes-book'),true);});

test('everyone reads, only the owner saves, stale saves are refused',async t=>{
 const {server,file,call}=await serve();t.after(()=>server.close());
 let r=await call('GET','agent@mu.com');
 assert.equal(r.status,200);assert.equal(r.data.notebook,null);assert.equal(r.data.revision,0);assert.equal(r.data.canEdit,false);
 r=await call('POST','agent@mu.com',{baseRevision:0,notebook:notebook()});
 assert.equal(r.status,403);assert.equal(fs.existsSync(file),false);
 r=await call('GET','lax@mu.com');assert.equal(r.data.canEdit,true);
 r=await call('POST','LAX@mu.com',{baseRevision:0,notebook:notebook()});
 assert.equal(r.status,200);assert.equal(r.data.revision,1);assert.equal(r.data.updatedBy,'lax@mu.com');
 r=await call('GET','agent@mu.com');
 assert.equal(r.data.revision,1);assert.equal(r.data.notebook.sections[0].title,'Flight Control');assert.equal(r.data.canEdit,false);
 r=await call('POST','lax@mu.com',{baseRevision:0,notebook:notebook('Old copy')});
 assert.equal(r.status,409);
 r=await call('POST','lax@mu.com',{baseRevision:1,notebook:{...notebook(),sections:[]}});
 assert.equal(r.status,200);assert.equal(r.data.revision,2);assert.deepEqual(r.data.notebook.sections,[]);
 assert.equal(JSON.parse(fs.readFileSync(file+'.bak','utf8')).revision,1);
});

test('invalid notebooks are rejected without changing the stored copy',async t=>{
 const {server,file,call}=await serve();t.after(()=>server.close());
 await call('POST','lax@mu.com',{baseRevision:0,notebook:notebook()});
 const bad=notebook();bad.sections[0].pages[0].marks[0].end=999;
 const r=await call('POST','lax@mu.com',{baseRevision:1,notebook:bad});
 assert.equal(r.status,400);assert.equal(JSON.parse(fs.readFileSync(file,'utf8')).revision,1);
 assert.equal((await call('GET')).data.canEdit,false);
});
