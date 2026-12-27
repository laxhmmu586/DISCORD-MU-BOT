const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const express=require('express');
const {CbsSqlite}=require('../cbsSqlite'),{register,createCasePhotos}=require('../cbsCasePhotos'),{privateApi,lbsApi}=require('../desktopProtection');
const book='book',jpeg=Buffer.concat([Buffer.from([0xff,0xd8,0xff,0xe0]),Buffer.alloc(200,7)]).toString('base64');
function fixture(t){
 const store=new CbsSqlite(':memory:'),directory=path.join(fs.mkdtempSync(path.join(os.tmpdir(),'cbs-photos-')),'photos');
 store.importBook(book,[{gid:0,title:'Cases',rows:[['Case Type'],['AHL'],['DPR']]},{gid:523026916,title:'Onhand',rows:[['Bag Tag'],['MU000001']]}]);
 t.after(()=>{store.db.close();fs.rmSync(path.dirname(directory),{recursive:true,force:true});});
 return {store,directory,options:{storage:{book,enabled:()=>true,local:()=>store},directory}};
}
async function serve(t,options,review=false){
 const app=express();app.use(express.json({limit:'60mb'}));app.use((req,_res,next)=>{req.reviewAccount=review;next();});register(app,options);
 const server=await new Promise(resolve=>{const s=app.listen(0,'127.0.0.1',()=>resolve(s));});t.after(()=>server.close());
 const base=`http://127.0.0.1:${server.address().port}/cbs-case-photos`;
 return {get:(suffix='')=>fetch(base+suffix),post:(suffix,body={})=>fetch(base+suffix,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})};
}
test('a photo is kept with its case, shown, and deleted, without changing the case',async t=>{
 const {store,directory,options}=fixture(t),api=await serve(t,options),revision=store.revision();
 const added=await api.post('',{kind:'onhand',rowNumber:'2',photo:jpeg,updatedBy:'Tester'});
 assert.equal(added.status,201);const {photo}=await added.json();assert.equal(photo.by,'Tester');
 assert.deepEqual((await (await api.get('?kind=onhand&rows=2')).json()).photos,[photo]);
 // Row 2 of the passenger table is another case.
 assert.deepEqual((await (await api.get('?kind=passenger&rows=2,3')).json()).photos,[]);
 const image=await api.get('/'+photo.id);assert.equal(image.headers.get('content-type'),'image/jpeg');
 assert.equal(Buffer.from(await image.arrayBuffer()).toString('base64'),jpeg);
 assert.equal(store.revision(),revision);
 assert.equal((await api.post(`/${photo.id}/delete`)).status,200);
 assert.equal((await api.post(`/${photo.id}/delete`)).status,404);
 assert.equal((await api.get('/'+photo.id)).status,404);assert.deepEqual(fs.readdirSync(directory),[]);
});
test('wrong cases, other files and too many photos are refused',async t=>{
 const {options}=fixture(t),api=await serve(t,options),good={kind:'passenger',rowNumber:2,photo:jpeg,updatedBy:'Tester'};
 const status=async change=>(await api.post('',{...good,...change})).status;
 assert.equal(await status({rowNumber:99}),404);assert.equal(await status({rowNumber:'2x'}),400);assert.equal(await status({kind:'constructor'}),400);
 assert.equal(await status({photo:Buffer.from('<svg></svg>').toString('base64')}),400);assert.equal(await status({photo:'data:image/jpeg;base64,'+jpeg}),400);
 assert.equal(await status({photo:'A'.repeat(3*1024*1024)}),413);assert.equal(await status({updatedBy:' '}),400);
 for(let i=0;i<20;i++)assert.equal(await status({}),201);
 assert.equal(await status({}),409);
 // Records has its own 20.
 assert.equal(await status({place:'record'}),201);assert.equal(await status({place:'elsewhere'}),400);
 assert.equal((await api.get('/..%2F..%2Fcbs.db')).status,404);assert.equal((await api.get('?kind=passenger&rows=')).status,400);
});
test('a photo says where it was added, and photos from before the split are chat photos',async t=>{
 const {store,options}=fixture(t);
 store.db.exec("CREATE TABLE cbs_case_photos(id TEXT PRIMARY KEY,kind TEXT NOT NULL,row_no INTEGER NOT NULL,at TEXT NOT NULL,by TEXT NOT NULL);INSERT INTO cbs_case_photos VALUES('old','passenger',2,'2026-12-26T00:00:00Z','Tester')");
 const api=await serve(t,options),good={kind:'passenger',rowNumber:2,photo:jpeg,updatedBy:'Tester'};
 for(const place of ['record','chat',undefined])assert.equal((await api.post('',{...good,place})).status,201);
 const {photos}=await (await api.get('?kind=passenger&rows=2')).json();
 assert.deepEqual(photos.map(photo=>photo.place).sort(),['chat','chat','chat','record']);
 assert.equal(photos[0].id,'old');assert.equal(photos[0].place,'chat');
});
test('photos go when their case is deleted, and the review account sees none',async t=>{
 const {store,directory,options}=fixture(t);let day='2026-12-26';
 const photos=createCasePhotos({...options,now:()=>new Date(day+'T12:00:00Z')});
 const old=photos.add({kind:'passenger',rowNumber:2,photo:jpeg,updatedBy:'Tester'});
 store.db.prepare('DELETE FROM cbs_rows WHERE gid=0 AND row_no=2').run();day='2026-12-27';
 const kept=photos.add({kind:'passenger',rowNumber:3,photo:jpeg,updatedBy:'Tester'});
 assert.equal(photos.read(old.id),null);assert.deepEqual(fs.readdirSync(directory),[kept.id+'.jpg']);
 const review=await serve(t,options,true);
 assert.deepEqual((await (await review.get('?kind=passenger&rows=3')).json()).photos,[]);assert.equal((await review.get('/'+kept.id)).status,404);
});
test('case photos need an approved device, and an LBS-only iPhone may use them',()=>{
 for(const p of ['/cbs-case-photos','/cbs-case-photos/x','/cbs-case-photos/x/delete']){assert.equal(privateApi(p),true);assert.equal(lbsApi(p),true);}
});
