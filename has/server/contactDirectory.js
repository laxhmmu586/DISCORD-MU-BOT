// Contact directory for the Admin > Contact page.
// Data lives in the employee SQLite database (contact_directory_contacts / contact_directory_codes).
// It was imported once from the MU STAFF Google Sheet with scripts/import-contact-directory.cjs;
// this module never calls Google. Cell values are never logged.
const express=require('express');
const GROUPS=['Staff','Bagroom','CBS','Operation'];
const MAX_VALUE=200;
const CONTACT_FIELDS={name:'name',phone:'phone',email:'email',hasEmail:'has_email',group:'group_name'};
const CODE_FIELDS={name:'name',code:'code',password:'password',level:'level',workGroup:'work_group',department:'department'};

// ---- pure helpers (also used by the one-time import script) ----
const clean=value=>String(value??'').replace(/\s+/g,' ').trim().replace(/\s*-\s*$/,'').trim();
function formatPhone(value){
 const text=clean(value);if(!text)return '';
 let digits=text.replace(/\D/g,'');if(digits.length===11&&digits[0]==='1')digits=digits.slice(1);
 return digits.length===10?`${digits.slice(0,3)}-${digits.slice(3,6)}-${digits.slice(6)}`:text;
}
const isEmail=value=>/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
const isWorkEmail=value=>/@hallmark-aviation\.com$/i.test(value);
const tokens=name=>String(name||'').toLowerCase().replace(/[^a-z\s]/g,' ').split(/\s+/).filter(Boolean);
const CODE_COLUMNS={'部门':'department','姓名':'name','工号':'code','密码':'password','级别':'level','工作组':'workGroup'};
// CODE tab: only the employee rows between the header row and the first fully blank row.
function parseCode(rows){
 const headerIndex=rows.findIndex(row=>(row||[]).some(cell=>clean(cell)==='工号'));
 if(headerIndex<0)throw Error('CODE tab header not found');
 const columns={};
 (rows[headerIndex]||[]).forEach((cell,index)=>{const key=CODE_COLUMNS[clean(cell)];if(key&&!(key in columns))columns[key]=index;});
 const out=[];
 for(let i=headerIndex+1;i<rows.length;i++){
  const row=rows[i];
  if(!row||!row.some(cell=>clean(cell)))break;
  const record={department:'',name:'',code:'',password:'',level:'',workGroup:''};
  for(const [key,index] of Object.entries(columns))record[key]=clean(row[index]);
  out.push(record);
 }
 return out;
}
// CONTACT tab: columns C:F → [name, phone, email, email]
function parseContacts(rows){
 const contacts=[];let title='',blank=true;
 for(const raw of rows){
  const cells=[0,1,2,3].map(i=>clean(raw?.[i]));
  if(!cells.some(Boolean)){if(!blank)title='';blank=true;continue;}
  blank=false;
  const [name,phone,...emails]=cells;
  if(name&&!phone&&!emails.some(Boolean)&&name===name.toUpperCase()&&/[A-Z]{3}/.test(name)){title=name;continue;}
  let group=title?title.charAt(0)+title.slice(1).toLowerCase():'Staff',display=name;
  const match=name.match(/^(bagroom|cbs)\s+(.+)$/i);
  if(match){group=match[1].toLowerCase()==='cbs'?'CBS':'Bagroom';display=match[2];}
  const valid=emails.filter(isEmail);
  contacts.push({group,name:display,phone:formatPhone(phone),email:valid.find(e=>!isWorkEmail(e))||'',hasEmail:valid.find(isWorkEmail)||''});
 }
 return contacts;
}
// For each code, the index of the contact it belongs to (or -1), by loose name match.
function matchCodes(contacts,codes){
 return codes.map(code=>{
  const set=new Set(tokens(code.name));if(!set.size)return -1;
  return contacts.findIndex(contact=>{
   if(contact.group!=='Staff'&&contact.group!=='Operation')return false;
   const mine=new Set(tokens(contact.name));if(!mine.size)return false;
   const [small,big]=set.size<=mine.size?[set,mine]:[mine,set];return [...small].every(t=>big.has(t));
  });
 });
}

// ---- database ----
function migrate(db){
 db.exec(`CREATE TABLE IF NOT EXISTS contact_directory_contacts(
  id INTEGER PRIMARY KEY AUTOINCREMENT,group_name TEXT NOT NULL,sort_order INTEGER NOT NULL,
  name TEXT NOT NULL DEFAULT '',phone TEXT NOT NULL DEFAULT '',email TEXT NOT NULL DEFAULT '',has_email TEXT NOT NULL DEFAULT '',
  revision INTEGER NOT NULL DEFAULT 1,created_at TEXT NOT NULL,updated_at TEXT NOT NULL,updated_by TEXT NOT NULL DEFAULT '');
 CREATE TABLE IF NOT EXISTS contact_directory_codes(
  id INTEGER PRIMARY KEY AUTOINCREMENT,contact_id INTEGER REFERENCES contact_directory_contacts(id) ON DELETE SET NULL,sort_order INTEGER NOT NULL,
  name TEXT NOT NULL DEFAULT '',code TEXT NOT NULL DEFAULT '',password TEXT NOT NULL DEFAULT '',level TEXT NOT NULL DEFAULT '',
  work_group TEXT NOT NULL DEFAULT '',department TEXT NOT NULL DEFAULT '',
  revision INTEGER NOT NULL DEFAULT 1,created_at TEXT NOT NULL,updated_at TEXT NOT NULL,updated_by TEXT NOT NULL DEFAULT '');
 CREATE TABLE IF NOT EXISTS contact_directory_meta(key TEXT PRIMARY KEY,value TEXT NOT NULL);`);
}
const fail=(message,status=400)=>{throw Object.assign(Error(message),{status});};
const conflict=()=>fail('This row was changed by someone else. The page has been refreshed.',409);
function cleanValue(field,value){
 const text=String(value??'').trim();
 if(text.length>MAX_VALUE)fail('Value is too long.');
 if((field==='email'||field==='hasEmail')&&text&&!isEmail(text))fail('Enter a valid email address.');
 if(field==='phone')return formatPhone(text);
 if(field==='group'&&!text)fail('Group cannot be empty.');
 return text;
}

function createContactDirectory({db,now=()=>new Date()}){
 migrate(db);
 const stamp=()=>now().toISOString();
 const TABLE={contact:'contact_directory_contacts',code:'contact_directory_codes'};
 const contactRow=r=>({id:r.id,group:r.group_name,sort:r.sort_order,name:r.name,phone:r.phone,email:r.email,hasEmail:r.has_email,revision:r.revision,updatedAt:r.updated_at});
 const codeRow=r=>({id:r.id,contactId:r.contact_id,sort:r.sort_order,name:r.name,code:r.code,password:r.password,level:r.level,workGroup:r.work_group,department:r.department,revision:r.revision,updatedAt:r.updated_at});
 function list(){
  const contacts=db.prepare('SELECT * FROM contact_directory_contacts ORDER BY sort_order,id').all().map(contactRow);
  const codes=db.prepare('SELECT * FROM contact_directory_codes ORDER BY sort_order,id').all().map(codeRow);
  const updatedAt=[...contacts,...codes].reduce((max,r)=>r.updatedAt>max?r.updatedAt:max,'');
  const groups=[...new Set([...GROUPS,...contacts.map(c=>c.group)])];
  return {groups,contacts,codes,updatedAt,stats:{contacts:contacts.length,codes:codes.length,matched:new Set(codes.filter(c=>c.contactId).map(c=>c.contactId)).size}};
 }
 const nextSort=(table,where='',...args)=>db.prepare(`SELECT COALESCE(MAX(sort_order),0)+1 AS n FROM ${table} ${where}`).get(...args).n;
 function update(kind,id,body,user){
  const fields=kind==='contact'?CONTACT_FIELDS:CODE_FIELDS,table=TABLE[kind];
  const field=String(body?.field||'');if(!Object.hasOwn(fields,field))fail('This field cannot be edited.');
  const value=cleanValue(field,body?.value);
  const current=db.prepare(`SELECT * FROM ${table} WHERE id=?`).get(Number(id));
  if(!current||current.revision!==Number(body?.revision))conflict();
  const sort=kind==='contact'&&field==='group'?nextSort(table,'WHERE group_name=?',value):current.sort_order;
  db.prepare(`UPDATE ${table} SET ${fields[field]}=?,sort_order=?,revision=revision+1,updated_at=?,updated_by=? WHERE id=? AND revision=?`).run(value,sort,stamp(),user,current.id,current.revision);
  return list();
 }
 const insertContact=db.transaction((body,user)=>{
  const group=cleanValue('group',body?.group||'Staff'),t=stamp(),values={};
  for(const field of ['name','phone','email','hasEmail'])values[field]=cleanValue(field,body?.fields?.[field]);
  return db.prepare('INSERT INTO contact_directory_contacts(group_name,sort_order,name,phone,email,has_email,created_at,updated_at,updated_by) VALUES (?,?,?,?,?,?,?,?,?)')
   .run(group,nextSort(TABLE.contact,'WHERE group_name=?',group),values.name,values.phone,values.email,values.hasEmail,t,t,user).lastInsertRowid;
 });
 const insertCode=db.transaction((body,user)=>{
  const t=stamp(),values={};
  for(const field of Object.keys(CODE_FIELDS))values[field]=cleanValue(field,body?.fields?.[field]);
  return db.prepare('INSERT INTO contact_directory_codes(contact_id,sort_order,name,code,password,level,work_group,department,created_at,updated_at,updated_by) VALUES (NULL,?,?,?,?,?,?,?,?,?,?)')
   .run(nextSort(TABLE.code),values.name,values.code,values.password,values.level,values.workGroup,values.department,t,t,user).lastInsertRowid;
 });
 function remove(kind,id,revision){
  const table=TABLE[kind];
  const current=db.prepare(`SELECT id,revision FROM ${table} WHERE id=?`).get(Number(id));
  if(!current||current.revision!==Number(revision))conflict();
  db.transaction(()=>{if(kind==='contact')db.prepare('UPDATE contact_directory_codes SET contact_id=NULL WHERE contact_id=?').run(current.id);db.prepare(`DELETE FROM ${table} WHERE id=?`).run(current.id);})();
  return list();
 }
 // One-time import (scripts/import-contact-directory.cjs). Idempotent: does nothing once data exists.
 const importData=db.transaction(({contacts,codes},user='import')=>{
  if(db.prepare("SELECT 1 FROM contact_directory_meta WHERE key='imported_at'").get()||db.prepare('SELECT 1 FROM contact_directory_contacts LIMIT 1').get()||db.prepare('SELECT 1 FROM contact_directory_codes LIMIT 1').get())return {skipped:true};
  const t=stamp(),ids=[],order={};
  for(const c of contacts){order[c.group]=(order[c.group]||0)+1;ids.push(db.prepare('INSERT INTO contact_directory_contacts(group_name,sort_order,name,phone,email,has_email,created_at,updated_at,updated_by) VALUES (?,?,?,?,?,?,?,?,?)').run(c.group,order[c.group],c.name,c.phone,c.email,c.hasEmail,t,t,user).lastInsertRowid);}
  const owners=matchCodes(contacts,codes);
  codes.forEach((c,i)=>db.prepare('INSERT INTO contact_directory_codes(contact_id,sort_order,name,code,password,level,work_group,department,created_at,updated_at,updated_by) VALUES (?,?,?,?,?,?,?,?,?,?,?)').run(owners[i]>=0?ids[owners[i]]:null,i+1,c.name,c.code,c.password,c.level,c.workGroup,c.department,t,t,user));
  db.prepare("INSERT INTO contact_directory_meta(key,value) VALUES('imported_at',?)").run(t);
  return {skipped:false,contacts:contacts.length,codes:codes.length,linked:owners.filter(i=>i>=0).length};
 });
 return {list,update,insertContact,insertCode,remove,importData};
}

function registerContactDirectory(app,{db,directory=createContactDirectory({db})}){
 // Mounted under /employee-admin-api so it inherits that API's sign-in, disabled-account,
 // admin/business-manager access check and the "hr" (Admin) page permission.
 const who=req=>String(req.employeeAdmin?.email||req.employeeAdmin?.uid||'');
 const handle=fn=>(req,res)=>{res.set('Cache-Control','private, no-store');try{res.json(fn(req));}catch(error){if(error?.status)return res.status(error.status).json({error:error.message});console.error('Contact directory error:',String(error?.message||'').slice(0,160));res.status(500).json({error:'Contact directory is unavailable right now.'});}};
 const json=express.json({limit:'8kb'});
 app.get('/employee-admin-api/contacts',handle(()=>directory.list()));
 app.patch('/employee-admin-api/contacts/:kind(contact|code)/:id(\\d+)',json,handle(req=>directory.update(req.params.kind,req.params.id,req.body,who(req))));
 app.post('/employee-admin-api/contacts/contact',json,handle(req=>{directory.insertContact(req.body,who(req));return directory.list();}));
 app.post('/employee-admin-api/contacts/code',json,handle(req=>{directory.insertCode(req.body,who(req));return directory.list();}));
 app.delete('/employee-admin-api/contacts/:kind(contact|code)/:id(\\d+)',handle(req=>directory.remove(req.params.kind,req.params.id,req.query.revision)));
 // POST forms of edit and delete: the api.mufcapp.net proxy only allows GET/POST/OPTIONS in CORS preflights,
 // so the www page uses these.
 app.post('/employee-admin-api/contacts/:kind(contact|code)/:id(\\d+)',json,handle(req=>directory.update(req.params.kind,req.params.id,req.body,who(req))));
 app.post('/employee-admin-api/contacts/:kind(contact|code)/:id(\\d+)/delete',json,handle(req=>directory.remove(req.params.kind,req.params.id,req.body?.revision)));
 return directory;
}

module.exports={createContactDirectory,registerContactDirectory,parseCode,parseContacts,matchCodes,formatPhone,GROUPS};
