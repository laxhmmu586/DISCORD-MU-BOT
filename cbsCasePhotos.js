'use strict';
// Photos staff add to an LBS case, in its chat or in its Records: a photo shows only where it was
// added. The pictures are files next to the
// CBS database, and the list is a table in it: nothing is written to the case itself, so case lists,
// Case Progress and the web page stay as they are.
const fs=require('node:fs'),path=require('node:path'),{randomUUID}=require('node:crypto');
const LIMIT=20,MAX_BYTES=2*1024*1024;
// Without a place it is a chat photo: clients from before the split upload from the chat.
const PLACES=['chat','record'];
// The table a case's row number belongs to.
const TABLES={
 passenger:()=>Number(process.env.CBS_SHEET_GID||0),
 wrong:()=>Number(process.env.WRONG_BAGGAGE_SHEET_GID||1615438730),
 onhand:()=>Number(process.env.CBS_UNRESOLVED_BAGGAGE_SHEET_GID||523026916),
};
const fail=(status,message)=>Object.assign(Error(message),{status});
const text=(value,length)=>String(value??'').replace(/[\u0000-\u001f\u007f]/g,' ').trim().slice(0,length);

function createCasePhotos({storage=require('./cbsStorage'),directory=process.env.CBS_PHOTO_DIR||path.join(__dirname,'data','cbs-photos'),now=()=>new Date()}={}){
 let ready=null,swept='';
 function db(){
  if(!storage.enabled())throw fail(503,'Case photos are not available.');
  const {db}=storage.local();
  if(ready!==db){db.exec(`CREATE TABLE IF NOT EXISTS cbs_case_photos(id TEXT PRIMARY KEY,kind TEXT NOT NULL,row_no INTEGER NOT NULL,at TEXT NOT NULL,by TEXT NOT NULL,place TEXT NOT NULL DEFAULT 'chat');CREATE INDEX IF NOT EXISTS cbs_case_photos_case ON cbs_case_photos(kind,row_no)`);
   if(!db.prepare('PRAGMA table_info(cbs_case_photos)').all().some(column=>column.name==='place'))db.exec("ALTER TABLE cbs_case_photos ADD COLUMN place TEXT NOT NULL DEFAULT 'chat'");
   ready=db;}
  return db;
 }
 const file=id=>path.join(directory,id+'.jpg');
 function parse(kind,row){
  if(!Object.hasOwn(TABLES,String(kind))||!/^[1-9]\d{0,8}$/.test(String(row)))throw fail(400,'Choose a valid case.');
  return {kind:String(kind),row:Number(row)};
 }
 const exists=(kind,row)=>Boolean(db().prepare('SELECT 1 FROM cbs_rows WHERE book=? AND gid=? AND row_no=?').get(storage.book,TABLES[kind](),row));
 const view=({id,at,by,place})=>({id,at,by,place});
 function list(kind,rows){
  const numbers=[...new Set(String(rows??'').split(','))].slice(0,50).map(row=>parse(kind,row).row);
  const read=db().prepare('SELECT id,at,by,place FROM cbs_case_photos WHERE kind=? AND row_no=?');
  return numbers.flatMap(row=>read.all(kind,row)).sort((a,b)=>a.at.localeCompare(b.at)).map(view);
 }
 function read(id){
  if(!/^[a-f0-9-]{36}$/.test(String(id))||!db().prepare('SELECT 1 FROM cbs_case_photos WHERE id=?').get(String(id)))return null;
  try{return fs.readFileSync(file(id));}catch(error){if(error.code==='ENOENT')return null;throw error;}
 }
 function remove(id){
  if(!db().prepare('DELETE FROM cbs_case_photos WHERE id=?').run(String(id)).changes)throw fail(404,'This photo is no longer in the case.');
  fs.rmSync(file(id),{force:true});
 }
 // Cases are deleted after three years; their photos go with them.
 function sweep(){
  const day=now().toISOString().slice(0,10);if(swept===day)return;swept=day;
  for(const photo of db().prepare('SELECT id,kind,row_no FROM cbs_case_photos').all())if(!exists(photo.kind,photo.row_no))remove(photo.id);
 }
 function add(body={}){
  const {kind,row}=parse(body.kind,body.rowNumber);
  if(!exists(kind,row))throw fail(404,'This case was not found.');
  const place=body.place===undefined?'chat':String(body.place);if(!PLACES.includes(place))throw fail(400,'Choose a valid place for the photo.');
  const by=text(body.updatedBy,160);if(!by)throw fail(400,'Your account could not be identified.');
  const base64=String(body.photo??'');
  if(base64.length>MAX_BYTES*4/3+4)throw fail(413,'This photo is too large.');
  const bytes=/^[A-Za-z0-9+/]+={0,2}$/.test(base64)?Buffer.from(base64,'base64'):Buffer.alloc(0);
  if(bytes.length<4||bytes[0]!==0xff||bytes[1]!==0xd8||bytes[2]!==0xff)throw fail(400,'Only JPEG photos can be added.');
  sweep();
  if(db().prepare('SELECT count(*) AS n FROM cbs_case_photos WHERE kind=? AND row_no=? AND place=?').get(kind,row,place).n>=LIMIT)throw fail(409,`${place==='chat'?'The comments':'The records'} of a case can have up to ${LIMIT} photos.`);
  const photo={id:randomUUID(),at:now().toISOString(),by,place};
  fs.mkdirSync(directory,{recursive:true,mode:0o700});
  fs.writeFileSync(file(photo.id),bytes,{mode:0o600});
  try{db().prepare('INSERT INTO cbs_case_photos(id,kind,row_no,at,by,place) VALUES(?,?,?,?,?,?)').run(photo.id,kind,row,photo.at,by,place);}
  catch(error){fs.rmSync(file(photo.id),{force:true});throw error;}
  return photo;
 }
 return {list,read,add,remove};
}

function register(app,options){
 const photos=createCasePhotos(options);
 const answer=run=>(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{return run(req,res);}
  catch(error){if(!error.status)console.error('CBS case photo error:',error);return res.status(error.status||500).json({error:error.status?error.message:'The photo could not be processed. Please try again.'});}
 };
 // The App Store review account sees no passenger data, and a photo cannot be masked.
 app.get('/cbs-case-photos',answer((req,res)=>res.json({photos:req.reviewAccount?[]:photos.list(req.query.kind,req.query.rows)})));
 app.get('/cbs-case-photos/:id',answer((req,res)=>{
  const image=req.reviewAccount?null:photos.read(req.params.id);
  return image?res.type('image/jpeg').send(image):res.status(404).json({error:'This photo is no longer in the case.'});
 }));
 app.post('/cbs-case-photos',answer((req,res)=>res.status(201).json({photo:photos.add(req.body)})));
 app.post('/cbs-case-photos/:id/delete',answer((req,res)=>{photos.remove(req.params.id);return res.json({deleted:true});}));
 return photos;
}
module.exports={createCasePhotos,register};
