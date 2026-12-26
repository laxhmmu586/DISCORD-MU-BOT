'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const express=require('express');
const {mountNotesBook,mountBroadcastBook}=require('../notesBook');
const {privateApi}=require('../desktopProtection');

const notebook=(title='Flight Control')=>({version:1,updatedAt:'',sections:[{id:'s1',title,pages:[{id:'p1',title:'EDIT FLIGHT',body:'FU MU586',marks:[{id:'m1',start:0,end:2,type:'color',value:'#ff0000'}]}]}]});

async function serve(mount=mountNotesBook,base_='/notes-book'){
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'notes-')),file=path.join(dir,'notes-book.json');
 const app=express();app.use(express.json({limit:'5mb'}));
 app.use((req,_res,next)=>{const email=req.get('x-test-user');if(email)req.desktopUser={uid:'u',email};next();});
 mount(app,{file});
 const server=await new Promise(resolve=>{const s=app.listen(0,'127.0.0.1',()=>resolve(s));});
 const base='http://127.0.0.1:'+server.address().port;
 const call=async(method,user,body,suffix='')=>{const r=await fetch(base+base_+suffix,{method,headers:{'Content-Type':'application/json',...(user?{'x-test-user':user}:{})},body:body&&JSON.stringify(body)});return {status:r.status,data:await r.json()};};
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

const PNG='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
const withPicture=()=>{const n=notebook();n.sections[0].pages[0]={id:'p1',title:'EDIT FLIGHT',body:'FU [Screenshot 1]',marks:[{id:'pic',start:3,end:17,type:'image',value:PNG}]};return n;};

test('the app reads pages without picture data and loads a picture by id',async t=>{
 const {server,call}=await serve();t.after(()=>server.close());
 await call('POST','lax@mu.com',{baseRevision:0,notebook:withPicture()});
 const {data}=await call('GET','agent@mu.com',undefined,'?view=app'),page=data.notebook.sections[0].pages[0];
 assert.deepEqual(page.marks,[{id:'pic',start:3,end:17,type:'image'}]);assert.match(page.tag,/^[0-9a-f]{16}$/);assert.equal(data.canEdit,false);
 assert.equal((await call('GET','agent@mu.com')).data.notebook.sections[0].pages[0].marks[0].value,PNG);
 const picture=await fetch('http://127.0.0.1:'+server.address().port+'/notes-book/image/pic');
 assert.equal(picture.headers.get('content-type'),'image/png');assert.equal(Buffer.from(await picture.arrayBuffer()).toString('base64'),PNG.split(',')[1]);
 assert.equal((await call('GET','agent@mu.com',undefined,'/image/none')).status,404);
});

test('the app changes one page or section at a time',async t=>{
 const {server,file,call}=await serve();t.after(()=>server.close());
 await call('POST','lax@mu.com',{baseRevision:0,notebook:withPicture()});
 const change=(user,c)=>call('POST',user,{change:c}),stored=()=>JSON.parse(fs.readFileSync(file,'utf8')).notebook.sections;
 const page=(await call('GET','lax@mu.com',undefined,'?view=app')).data.notebook.sections[0].pages[0];
 const edit={type:'savePage',sectionId:'s1',pageId:'p1',tag:page.tag,title:'EDIT',body:'NEW FU [Screenshot 1]',marks:[{id:'pic',start:7,end:21,type:'image'}]};
 assert.equal((await change('agent@mu.com',edit)).status,403);
 // Another section added meanwhile does not get in the way, and the picture keeps its data.
 assert.equal((await change('lax@mu.com',{type:'addSection',sectionId:'s2',title:' VISA '})).status,200);
 let r=await change('lax@mu.com',edit);
 assert.equal(r.status,200);assert.equal(r.data.revision,3);assert.equal(r.data.canEdit,true);assert.equal(r.data.notebook.sections[0].pages[0].marks[0].value,undefined);
 assert.equal(stored()[0].pages[0].marks[0].value,PNG);assert.equal(stored()[1].title,'VISA');
 // The page has changed since it was loaded.
 r=await change('lax@mu.com',{...edit,body:'OLD',marks:[]});assert.equal(r.status,409);assert.equal(stored()[0].pages[0].body,'NEW FU [Screenshot 1]');
 assert.equal((await change('lax@mu.com',{type:'addPage',sectionId:'s2',pageId:'p2',title:'LAO',body:'',marks:[]})).status,200);
 assert.equal((await change('lax@mu.com',{type:'deleteSection',sectionId:'s2'})).status,409);
 // The app says how many pages go too; another number means that it showed an older section.
 assert.equal((await change('lax@mu.com',{type:'deleteSection',sectionId:'s2',pages:2})).status,409);
 assert.equal((await change('agent@mu.com',{type:'orderSections',sectionIds:['s2','s1']})).status,403);
 assert.equal((await change('lax@mu.com',{type:'orderSections',sectionIds:['s2']})).status,200);
 assert.deepEqual(stored().map(s=>s.id),['s2','s1']);
 assert.equal((await change('lax@mu.com',{type:'orderSections',sectionIds:['s1','s2']})).status,200);
 const p2=(await call('GET','lax@mu.com',undefined,'?view=app')).data.notebook.sections[1].pages[0];
 assert.equal((await change('lax@mu.com',{type:'deletePage',sectionId:'s2',pageId:'p2',tag:p2.tag})).status,200);
 assert.equal((await change('lax@mu.com',{type:'renameSection',sectionId:'s2',title:''})).status,400);
 assert.equal((await change('lax@mu.com',{type:'deleteSection',sectionId:'s2'})).status,200);
 assert.equal((await change('lax@mu.com',{type:'other'})).status,400);
 assert.deepEqual(stored().map(s=>s.id),['s1']);
});

test('a section with pages can be deleted when the count is confirmed, and is kept beside the book',async t=>{
 const {server,file,call}=await serve(mountNotesBook,'/notes-book');t.after(()=>server.close());
 const change=c=>call('POST','lax@mu.com',{change:c});
 assert.equal((await change({type:'addSection',sectionId:'s9',title:'Old'})).status,200);
 assert.equal((await change({type:'addPage',sectionId:'s9',pageId:'p9',title:'Page',body:'Text',marks:[]})).status,200);
 const r=await change({type:'deleteSection',sectionId:'s9',pages:1});
 assert.equal(r.status,200);assert.deepEqual(r.data.notebook.sections,[]);
 const dir=path.dirname(file),kept=fs.readdirSync(dir).filter(n=>n.startsWith(path.basename(file)+'.deleted-'));
 assert.equal(kept.length,1);
 const saved=JSON.parse(fs.readFileSync(path.join(dir,kept[0]),'utf8'));
 assert.equal(saved.section.pages[0].body,'Text');assert.equal(saved.deletedBy,'lax@mu.com');
});

test('Broadcast is its own book with Departure and Arrival, behind the same guard',async t=>{
 const {server,file,call}=await serve(mountBroadcastBook,'/notes-broadcast');t.after(()=>server.close());
 assert.equal(privateApi('/notes-broadcast'),true);
 let r=await call('GET','agent@mu.com',undefined,'?view=app');
 assert.deepEqual(r.data.notebook.sections,[{id:'departure',title:'Departure',pages:[]},{id:'arrival',title:'Arrival',pages:[]}]);
 const add={change:{type:'addPage',sectionId:'arrival',pageId:'a1',title:'Carousel',body:'Good morning',marks:[]}};
 assert.equal((await call('POST','agent@mu.com',add)).status,403);
 r=await call('POST','lax@mu.com',add);assert.equal(r.status,200);
 assert.equal(JSON.parse(fs.readFileSync(file,'utf8')).notebook.sections[1].pages[0].title,'Carousel');
});

test('Broadcast categories can be added, renamed, ordered and deleted; their pages stay',async t=>{
 const {server,call}=await serve(mountBroadcastBook,'/notes-broadcast');t.after(()=>server.close());
 const change=(user,c)=>call('POST',user,{change:{sectionId:'departure',...c}});
 const add=(pageId,title)=>change('lax@mu.com',{type:'addPage',pageId,title,body:'Text',marks:[]});
 await add('b1','【LOUNGE】One');await add('b2','【BOARDING】Two');
 assert.equal((await change('agent@mu.com',{type:'addGroup',title:'Delay'})).status,403);
 let r=await change('lax@mu.com',{type:'addGroup',title:' delay '});
 assert.equal(r.status,200);const now=()=>r.data.notebook.sections[0];
 assert.deepEqual(now().groups,['LOUNGE','BOARDING','DELAY']);
 assert.equal((await change('lax@mu.com',{type:'addGroup',title:'Lounge'})).status,400);
 assert.equal((await change('lax@mu.com',{type:'addGroup',title:'【】'})).status,400);
 r=await change('lax@mu.com',{type:'orderGroups',groups:['DELAY','BOARDING','LOUNGE']});
 assert.deepEqual(now().groups,['DELAY','BOARDING','LOUNGE']);
 r=await change('lax@mu.com',{type:'renameGroup',group:'BOARDING',title:'Gate'});
 assert.deepEqual(now().groups,['DELAY','GATE','LOUNGE']);assert.equal(now().pages[1].title,'【GATE】Two');
 r=await change('lax@mu.com',{type:'deleteGroup',group:'LOUNGE'});
 assert.deepEqual(now().groups,['DELAY','GATE']);assert.deepEqual(now().pages.map(p=>p.title),['One','【GATE】Two']);
 r=await call('GET','agent@mu.com',undefined,'?view=app');
 assert.deepEqual(r.data.notebook.sections[0].groups,['DELAY','GATE']);
});

test('a private section is only for the server owners, and a Desktop save cannot open it',async t=>{
 const {server,call}=await serve();t.after(()=>server.close());
 const book=withPicture();book.sections.push({id:'s2',title:'Open',pages:[]});
 await call('POST','lax@mu.com',{baseRevision:0,notebook:book});
 let r=await call('POST','lax@mu.com',{change:{type:'setPrivate',sectionId:'s1',private:true}});
 assert.equal(r.status,200);assert.equal(r.data.notebook.sections[0].private,true);
 for(const view of ['','?view=app']){
  r=await call('GET','agent@mu.com',undefined,view);
  assert.deepEqual(r.data.notebook.sections.map(s=>s.id),['s2']);assert.doesNotMatch(JSON.stringify(r.data),/EDIT FLIGHT|Flight Control/);
 }
 const picture=user=>fetch('http://127.0.0.1:'+server.address().port+'/notes-book/image/pic',{headers:{'x-test-user':user}}).then(x=>x.status);
 assert.equal(await picture('agent@mu.com'),404);assert.equal(await picture('lax@mu.com'),200);
 r=await call('GET','lax@mu.com');assert.equal(r.data.notebook.sections.length,2);
 const desktop=structuredClone(r.data.notebook);for(const s of desktop.sections)delete s.private;
 r=await call('POST','lax@mu.com',{baseRevision:r.data.revision,notebook:desktop});assert.equal(r.status,200);
 assert.deepEqual((await call('GET','agent@mu.com')).data.notebook.sections.map(s=>s.id),['s2']);
 await call('POST','lax@mu.com',{change:{type:'setPrivate',sectionId:'s1',private:false}});
 assert.equal((await call('GET','agent@mu.com')).data.notebook.sections.length,2);
});
