'use strict';
function createStore(db,normalize){
 const columns=new Set(db.prepare('PRAGMA table_info(reissue_reports)').all().map(c=>c.name));
 for(const [name,type] of [['revision','INTEGER NOT NULL DEFAULT 0'],['deleted_at',"TEXT NOT NULL DEFAULT ''"],['edited','INTEGER NOT NULL DEFAULT 0']])if(!columns.has(name))db.exec(`ALTER TABLE reissue_reports ADD COLUMN ${name} ${type}`);
 db.exec(`CREATE TABLE IF NOT EXISTS reissue_source_keys(source_key TEXT PRIMARY KEY,record_key TEXT NOT NULL);
 CREATE TABLE IF NOT EXISTS reissue_changes(id INTEGER PRIMARY KEY,record_key TEXT NOT NULL,action TEXT NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL,before_data TEXT NOT NULL,after_data TEXT NOT NULL);
 INSERT OR IGNORE INTO reissue_source_keys SELECT key,key FROM reissue_reports;`);
 const get=db.prepare('SELECT * FROM reissue_reports WHERE key=?');
 const alias=db.prepare('SELECT record_key FROM reissue_source_keys WHERE source_key=?');
 const addAlias=db.prepare('INSERT OR IGNORE INTO reissue_source_keys VALUES(?,?)');
 const publicRow=r=>r&&!r.deleted_at?{key:r.key,date:r.date,passenger:r.passenger,oldTicket:r.old_ticket,newTicket:r.new_ticket,issuedAt:r.issued_at,locator:r.locator,remark:r.remark,revision:r.revision}:null;
 const resolve=key=>get.get(alias.get(String(key||''))?.record_key||String(key||''));
 const error=(message,status=400)=>Object.assign(Error(message),{status});
 const requireRow=key=>{const r=resolve(key);if(!r||r.deleted_at)throw error('This record was deleted or no longer exists. Refresh the report.',404);return r;};
 const checkRevision=(r,revision,required=true)=>{if(!required&&revision===undefined)return;if(!Number.isInteger(revision)||revision!==r.revision)throw error('This record changed on another computer. Refresh the report before saving.',409);};
 const audit=(action,before,after,actor)=>db.prepare('INSERT INTO reissue_changes(record_key,action,actor,at,before_data,after_data) VALUES(?,?,?,?,?,?)').run(before?.key||after.key,action,String(actor||''),new Date().toISOString(),JSON.stringify(before||{}),JSON.stringify(after||{}));
 function put(input,actor,{manual=false}={}){
  if(!Array.isArray(input)||input.length>100)throw error('Send up to 100 reissue records.');const rows=input.map(normalize);
  db.transaction(()=>{for(const r of rows){
   const previous=resolve(r.key);
   if(previous&&(previous.deleted_at||previous.edited)){
    if(manual)throw error(previous.deleted_at?'This record was deleted. It cannot be added again automatically.':'This record already exists and was corrected. Double-click the saved record to edit it.',409);
    continue; // Old logs cannot undo a correction or resurrect a deleted record.
   }
   if(previous&&(previous.date!==r.date||previous.passenger!==r.passenger))throw error('Reissue identity conflicts with a saved record.',409);
   if(!previous){db.prepare('INSERT INTO reissue_reports(key,date,passenger,old_ticket,new_ticket,issued_at,locator,actor) VALUES(?,?,?,?,?,?,?,?)').run(r.key,r.date,r.passenger,r.oldTicket,r.newTicket,r.issuedAt,r.locator,String(actor||''));addAlias.run(r.key,r.key);}
  }})();return {saved:true,keys:rows.map(r=>r.key)};
 }
 function query({from='',to=''}={}){
  const valid=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&new Date(d+'T12:00:00Z').toISOString().slice(0,10)===d;
  if(from&&!valid(from)||to&&!valid(to)||from&&to&&from>to)throw error('Invalid date range.');
  return db.prepare("SELECT * FROM reissue_reports WHERE deleted_at='' AND (?='' OR date>=?) AND (?='' OR date<=?) ORDER BY date DESC,issued_at DESC,key").all(from,from,to,to).map(publicRow);
 }
 function edit(body,actor){return db.transaction(()=>{
  const r=requireRow(body.key);checkRevision(r,body.revision);
  if(!['date','passenger','oldTicket','newTicket'].includes(body.field)||typeof body.value!=='string')throw error('Choose a valid field to edit.');
  const current=publicRow(r),next=normalize({...current,[body.field]:body.value});
  const owner=alias.get(next.key);if(owner&&owner.record_key!==r.key)throw error('These ticket numbers already belong to another record.',409);
  if(next.newTicket!==r.new_ticket&&db.prepare("SELECT key FROM reissue_reports WHERE new_ticket=? AND key<>? AND deleted_at='' LIMIT 1").get(next.newTicket,r.key))throw error('This new ticket number is already saved under another record.',409);
  if(next.date===r.date&&next.passenger===r.passenger&&next.oldTicket===r.old_ticket&&next.newTicket===r.new_ticket)return {saved:true,record:current};
  db.prepare('UPDATE reissue_reports SET date=?,passenger=?,old_ticket=?,new_ticket=?,edited=1,revision=revision+1 WHERE key=?').run(next.date,next.passenger,next.oldTicket,next.newTicket,r.key);
  addAlias.run(next.key,r.key);const updated=get.get(r.key);audit('edit:'+body.field,r,updated,actor);return {saved:true,record:publicRow(updated)};
 })();}
 function remove(body,actor){return db.transaction(()=>{
  const r=resolve(body.key);if(!r)throw error('Record not found.',404);if(r.deleted_at)return {deleted:true,key:r.key};checkRevision(r,body.revision);
  db.prepare('UPDATE reissue_reports SET deleted_at=?,edited=1,revision=revision+1 WHERE key=?').run(new Date().toISOString(),r.key);
  audit('delete',r,get.get(r.key),actor);return {deleted:true,key:r.key};
 })();}
 function remark(key,value,revision,actor){return db.transaction(()=>{
  if(typeof value!=='string'||value.length>1000)throw error('Invalid remark.');const r=requireRow(key);checkRevision(r,revision,false);
  if(r.remark!==value){db.prepare('UPDATE reissue_reports SET remark=?,revision=revision+1 WHERE key=?').run(value,r.key);audit('remark',r,get.get(r.key),actor);}
  return {saved:true,remark:value,record:publicRow(get.get(r.key))};
 })();}
 return {put,query,edit,remove,remark,find:key=>publicRow(resolve(key))};
}
module.exports={createStore};
