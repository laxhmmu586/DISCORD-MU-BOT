// Contact directory for the Admin > Contact page.
// Data lives in the employee SQLite database (contact_directory_contacts / contact_directory_codes).
// It was imported once from the MU STAFF Google Sheet with scripts/import-contact-directory.cjs;
// this module never calls Google. Cell values are never logged.
const express=require('express');
const GROUPS=['Staff','Bagroom','CBS','Operation'];
const MAX_VALUE=200;
const CONTACT_FIELDS={name:'name',phone:'phone',email:'email',hasEmail:'has_email',group:'group_name',employeeId:'employee_id'};
// Account tab: site sign-ins (owner only, see accountAccess). Never returned to anyone else, never logged.
const ACCOUNT_FIELDS={site:'site',url:'url',username:'username',password:'password',note:'note'};
const CODE_FIELDS={name:'name',code:'code',password:'password',level:'level',workGroup:'work_group',department:'department',group:'group_name',employeeId:'employee_id'};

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
 CREATE TABLE IF NOT EXISTS contact_directory_meta(key TEXT PRIMARY KEY,value TEXT NOT NULL);
 CREATE TABLE IF NOT EXISTS contact_directory_groups(
  id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL UNIQUE COLLATE NOCASE,sort_order INTEGER NOT NULL,
  revision INTEGER NOT NULL DEFAULT 1,created_at TEXT NOT NULL,updated_at TEXT NOT NULL,updated_by TEXT NOT NULL DEFAULT '');
 CREATE TABLE IF NOT EXISTS contact_directory_accounts(
  id INTEGER PRIMARY KEY AUTOINCREMENT,sort_order INTEGER NOT NULL,
  site TEXT NOT NULL DEFAULT '',url TEXT NOT NULL DEFAULT '',username TEXT NOT NULL DEFAULT '',password TEXT NOT NULL DEFAULT '',note TEXT NOT NULL DEFAULT '',
  revision INTEGER NOT NULL DEFAULT 1,created_at TEXT NOT NULL,updated_at TEXT NOT NULL,updated_by TEXT NOT NULL DEFAULT '');`);
}
function addColumn(db,table,column,type){
 if(!db.prepare(`PRAGMA table_info(${table})`).all().some(c=>c.name===column))db.exec(`ALTER TABLE ${table} ADD COLUMN ${column} ${type}`);
}
function addEmployeeColumn(db){
 addColumn(db,'contact_directory_contacts','employee_id','TEXT');
 // Codes share the contact groups and link to employee profiles too.
 addColumn(db,'contact_directory_codes','group_name',"TEXT NOT NULL DEFAULT ''");
 addColumn(db,'contact_directory_codes','employee_id','TEXT');
}
// Employee profiles live in the employee store (pbb_employees, same database); avatars in employee_avatars.
function readEmployees(db){
 if(!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='pbb_employees'").get())return [];
 const row=db.prepare('SELECT data FROM pbb_employees WHERE singleton=1').get();
 try{return (JSON.parse(row?.data||'{}').employees||[]).filter(e=>e&&e.id);}catch{return [];}
}
// Unique employee whose name (or nickname) has the same words as `name` (one set contained in the other).
function employeeByName(name,employees){
 const mine=new Set(tokens(name));if(!mine.size)return null;
 const same=words=>{const other=new Set(tokens(words));if(!other.size)return false;const [small,big]=mine.size<=other.size?[mine,other]:[other,mine];return [...small].every(t=>big.has(t));};
 const hits=employees.filter(e=>!e.accountDisabled&&(same(e.name)||same(e.nickname)));
 return hits.length===1?hits[0]:null;
}
const digits=value=>String(value||'').replace(/\D/g,'').slice(-10);
const lower=value=>String(value||'').trim().toLowerCase();
// For each contact without a link: unique match on email (personal or company), else on a 10-digit phone.
function autoLink(contacts,employees){
 const links=new Map(),taken=new Set(contacts.filter(c=>c.employee_id).map(c=>c.employee_id));
 for(const contact of contacts){
  if(contact.employee_id)continue;
  const emails=[contact.email,contact.has_email].map(lower).filter(Boolean),phone=digits(contact.phone);
  let hits=employees.filter(e=>emails.some(m=>m===lower(e.email)||m===lower(e.companyEmail)));
  if(!hits.length&&phone.length===10)hits=employees.filter(e=>digits(e.phone)===phone);
  if(hits.length===1&&!taken.has(hits[0].id)){links.set(contact.id,hits[0].id);taken.add(hits[0].id);}
 }
 return links;
}
// Groups used to be a fixed list; seed the table once with that list plus any group a contact already uses.
function seedGroups(db,stamp){
 if(db.prepare('SELECT 1 FROM contact_directory_groups LIMIT 1').get())return;
 const names=[...new Set([...GROUPS,...db.prepare('SELECT DISTINCT group_name AS g FROM contact_directory_contacts').all().map(r=>r.g)])];
 const t=stamp(),insert=db.prepare('INSERT OR IGNORE INTO contact_directory_groups(name,sort_order,created_at,updated_at,updated_by) VALUES (?,?,?,?,?)');
 db.transaction(()=>names.forEach((name,i)=>insert.run(name,i+1,t,t,'migration')))();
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
 const stamp=()=>now().toISOString();
 migrate(db);seedGroups(db,stamp);addEmployeeColumn(db);
 // Link contacts to employee profiles once (after that, links are set by hand on the page).
 if(!db.prepare("SELECT 1 FROM contact_directory_meta WHERE key='employee_links_at'").get()&&db.prepare('SELECT 1 FROM contact_directory_contacts LIMIT 1').get()){
  const links=autoLink(db.prepare('SELECT * FROM contact_directory_contacts').all(),readEmployees(db)),set=db.prepare('UPDATE contact_directory_contacts SET employee_id=? WHERE id=?');
  db.transaction(()=>{for(const [id,employeeId] of links)set.run(employeeId,id);db.prepare("INSERT INTO contact_directory_meta(key,value) VALUES('employee_links_at',?)").run(stamp());})();
 }
 // Codes without a group go to their contact's group (else the first group), keeping their order.
 // Once, codes are linked to a profile: their contact's profile, else a unique name match.
 const placeCodes=db.transaction(()=>{
  const groups=db.prepare('SELECT name FROM contact_directory_groups ORDER BY sort_order,id').all().map(g=>g.name);
  const fallback=groups.find(g=>g.toLowerCase()==='staff')||groups[0]||'Staff';
  const known=new Set(groups.map(g=>g.toLowerCase()));
  const loose=db.prepare(`SELECT c.id,k.group_name AS contact_group FROM contact_directory_codes c LEFT JOIN contact_directory_contacts k ON k.id=c.contact_id WHERE c.group_name IS NULL OR c.group_name='' ORDER BY c.sort_order,c.id`).all();
  if(loose.length){
   const set=db.prepare('UPDATE contact_directory_codes SET group_name=? WHERE id=?');
   for(const r of loose)set.run(r.contact_group&&known.has(r.contact_group.toLowerCase())?groups.find(g=>g.toLowerCase()===r.contact_group.toLowerCase()):fallback,r.id);
   const renumber=db.prepare('UPDATE contact_directory_codes SET sort_order=? WHERE id=?'),seen={};
   for(const r of db.prepare('SELECT id,group_name FROM contact_directory_codes ORDER BY sort_order,id').all())renumber.run(seen[r.group_name]=(seen[r.group_name]||0)+1,r.id);
  }
  if(db.prepare("SELECT 1 FROM contact_directory_meta WHERE key='code_links_at'").get()||!db.prepare('SELECT 1 FROM contact_directory_codes LIMIT 1').get())return;
  const employees=readEmployees(db),exists=new Set(employees.map(e=>e.id)),link=db.prepare('UPDATE contact_directory_codes SET employee_id=? WHERE id=?');
  for(const r of db.prepare('SELECT c.id,c.name,k.employee_id AS contact_employee FROM contact_directory_codes c LEFT JOIN contact_directory_contacts k ON k.id=c.contact_id WHERE c.employee_id IS NULL').all()){
   const id=r.contact_employee&&exists.has(r.contact_employee)?r.contact_employee:employeeByName(r.name,employees)?.id;
   if(id)link.run(id,r.id);
  }
  db.prepare("INSERT INTO contact_directory_meta(key,value) VALUES('code_links_at',?)").run(stamp());
 });
 placeCodes();
 const TABLE={contact:'contact_directory_contacts',code:'contact_directory_codes',account:'contact_directory_accounts'};
 const contactRow=r=>({id:r.id,employeeId:r.employee_id||'',group:r.group_name,sort:r.sort_order,name:r.name,phone:r.phone,email:r.email,hasEmail:r.has_email,revision:r.revision,updatedAt:r.updated_at});
 const codeRow=r=>({id:r.id,contactId:r.contact_id,employeeId:r.employee_id||'',group:r.group_name,sort:r.sort_order,name:r.name,code:r.code,password:r.password,level:r.level,workGroup:r.work_group,department:r.department,revision:r.revision,updatedAt:r.updated_at});
 function list(){
  const contacts=db.prepare('SELECT * FROM contact_directory_contacts ORDER BY sort_order,id').all().map(contactRow);
  const codes=db.prepare('SELECT * FROM contact_directory_codes ORDER BY sort_order,id').all().map(codeRow);
  const updatedAt=[...contacts,...codes].reduce((max,r)=>r.updatedAt>max?r.updatedAt:max,'');
  // Employee list for the link picker; avatars only for linked employees (they are inline images).
  const linked=new Set([...contacts,...codes].map(c=>c.employeeId).filter(Boolean)),hasAvatars=db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='employee_avatars'").get();
  const avatar=id=>hasAvatars&&linked.has(id)?db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?').get(id)?.data||'':'';
  const employees=readEmployees(db).filter(e=>!e.accountDisabled).map(e=>({id:e.id,name:e.name||'',nickname:e.nickname||'',position:e.position||'',avatar:avatar(e.id)}));
  const groupRows=db.prepare('SELECT * FROM contact_directory_groups ORDER BY sort_order,id').all();
  const known=new Set(groupRows.map(g=>g.name.toLowerCase()));
  const groupList=[...groupRows.map(g=>({id:g.id,name:g.name,revision:g.revision})),...[...new Set([...contacts,...codes].map(c=>c.group).filter(Boolean))].filter(n=>!known.has(n.toLowerCase())).map(name=>({id:null,name,revision:0}))];
  return {groups:groupList.map(g=>g.name),groupList,employees,contacts,codes,updatedAt,stats:{contacts:contacts.length,codes:codes.length,matched:new Set(codes.filter(c=>c.contactId).map(c=>c.contactId)).size}};
 }
 const nextSort=(table,where='',...args)=>db.prepare(`SELECT COALESCE(MAX(sort_order),0)+1 AS n FROM ${table} ${where}`).get(...args).n;
 function update(kind,id,body,user){
  const fields=kind==='contact'?CONTACT_FIELDS:kind==='account'?ACCOUNT_FIELDS:CODE_FIELDS,table=TABLE[kind];
  const field=String(body?.field||'');if(!Object.hasOwn(fields,field))fail('This field cannot be edited.');
  let value=cleanValue(field,body?.value);
  if(field==='group')value=groupName(value);
  if(field==='employeeId'&&value&&!readEmployees(db).some(e=>e.id===value))fail('That employee no longer exists. The page has been refreshed.',409);
  const current=db.prepare(`SELECT * FROM ${table} WHERE id=?`).get(Number(id));
  if(!current||current.revision!==Number(body?.revision))conflict();
  const sort=field==='group'&&value!==current.group_name?nextSort(table,'WHERE group_name=?',value):current.sort_order;
  db.prepare(`UPDATE ${table} SET ${fields[field]}=?,sort_order=?,revision=revision+1,updated_at=?,updated_by=? WHERE id=? AND revision=?`).run(value,sort,stamp(),user,current.id,current.revision);
  return list();
 }
 const insertContact=db.transaction((body,user)=>{
  const group=groupName(cleanValue('group',body?.group||'Staff')),t=stamp(),values={};
  for(const field of ['name','phone','email','hasEmail'])values[field]=cleanValue(field,body?.fields?.[field]);
  return db.prepare('INSERT INTO contact_directory_contacts(group_name,sort_order,name,phone,email,has_email,created_at,updated_at,updated_by) VALUES (?,?,?,?,?,?,?,?,?)')
   .run(group,nextSort(TABLE.contact,'WHERE group_name=?',group),values.name,values.phone,values.email,values.hasEmail,t,t,user).lastInsertRowid;
 });
 const insertCode=db.transaction((body,user)=>{
  const group=groupName(cleanValue('group',body?.group||db.prepare('SELECT name FROM contact_directory_groups ORDER BY sort_order,id').get()?.name||'Staff')),t=stamp(),values={};
  for(const field of ['name','code','password','level','workGroup','department'])values[field]=cleanValue(field,body?.fields?.[field]);
  return db.prepare('INSERT INTO contact_directory_codes(contact_id,group_name,sort_order,name,code,password,level,work_group,department,created_at,updated_at,updated_by) VALUES (NULL,?,?,?,?,?,?,?,?,?,?,?)')
   .run(group,nextSort(TABLE.code,'WHERE group_name=?',group),values.name,values.code,values.password,values.level,values.workGroup,values.department,t,t,user).lastInsertRowid;
 });
 const accountRow=r=>({id:r.id,sort:r.sort_order,site:r.site,url:r.url,username:r.username,password:r.password,note:r.note,revision:r.revision,updatedAt:r.updated_at});
 const listAccounts=()=>db.prepare('SELECT * FROM contact_directory_accounts ORDER BY sort_order,id').all().map(accountRow);
 function insertAccount(body,user){
  const t=stamp(),values={};
  for(const field of Object.keys(ACCOUNT_FIELDS))values[field]=cleanValue(field,body?.fields?.[field]);
  return db.prepare('INSERT INTO contact_directory_accounts(sort_order,site,url,username,password,note,created_at,updated_at,updated_by) VALUES (?,?,?,?,?,?,?,?,?)')
   .run(nextSort(TABLE.account),values.site,values.url,values.username,values.password,values.note,t,t,user).lastInsertRowid;
 }
 function remove(kind,id,revision){
  const table=TABLE[kind];
  const current=db.prepare(`SELECT id,revision FROM ${table} WHERE id=?`).get(Number(id));
  if(!current||current.revision!==Number(revision))conflict();
  db.transaction(()=>{if(kind==='contact')db.prepare('UPDATE contact_directory_codes SET contact_id=NULL WHERE contact_id=?').run(current.id);db.prepare(`DELETE FROM ${table} WHERE id=?`).run(current.id);})();
  return list();
 }
 // Drag and drop: put one contact into `group`, just before `beforeId` (or at the end), and renumber that group.
 const moveRow=db.transaction((kind,id,body,user)=>{
  const table=TABLE[kind];
  const current=db.prepare(`SELECT * FROM ${table} WHERE id=?`).get(Number(id));
  if(!current||current.revision!==Number(body?.revision))conflict();
  const group=groupName(cleanValue('group',body?.group));
  const ids=db.prepare(`SELECT id FROM ${table} WHERE group_name=? COLLATE NOCASE AND id<>? ORDER BY sort_order,id`).all(group,current.id).map(r=>r.id);
  const before=body?.beforeId==null?-1:ids.indexOf(Number(body.beforeId));
  if(body?.beforeId!=null&&before<0)conflict();
  ids.splice(before<0?ids.length:before,0,current.id);
  const t=stamp(),setSort=db.prepare(`UPDATE ${table} SET sort_order=? WHERE id=?`);
  ids.forEach((rowId,i)=>setSort.run(i+1,rowId));
  if(current.group_name!==group)db.prepare(`UPDATE ${table} SET group_name=?,revision=revision+1,updated_at=?,updated_by=? WHERE id=?`).run(group,t,user,current.id);
  else db.prepare(`UPDATE ${table} SET updated_at=?,updated_by=? WHERE id=?`).run(t,user,current.id);
 });
 // ---- groups ----
 function groupName(name){const row=db.prepare('SELECT name FROM contact_directory_groups WHERE name=? COLLATE NOCASE').get(name);if(!row)fail('That group no longer exists. The page has been refreshed.',409);return row.name;}
 function cleanGroup(value){const name=String(value??'').replace(/\s+/g,' ').trim();if(!name)fail('Enter a group name.');if(name.length>40)fail('Group name is too long (40 characters max).');return name;}
 const taken=(name,id=0)=>db.prepare('SELECT 1 FROM contact_directory_groups WHERE name=? COLLATE NOCASE AND id<>?').get(name,id);
 function addGroup(body,user){
  const name=cleanGroup(body?.name);if(taken(name))fail('A group with that name already exists.');
  const t=stamp();db.prepare('INSERT INTO contact_directory_groups(name,sort_order,created_at,updated_at,updated_by) VALUES (?,?,?,?,?)').run(name,nextSort('contact_directory_groups'),t,t,user);
  return list();
 }
 const renameGroup=db.transaction((id,body,user)=>{
  const current=db.prepare('SELECT * FROM contact_directory_groups WHERE id=?').get(Number(id));
  if(!current||current.revision!==Number(body?.revision))conflict();
  const name=cleanGroup(body?.name);if(taken(name,current.id))fail('A group with that name already exists.');
  const t=stamp();
  db.prepare('UPDATE contact_directory_groups SET name=?,revision=revision+1,updated_at=?,updated_by=? WHERE id=?').run(name,t,user,current.id);
  for(const table of [TABLE.contact,TABLE.code])db.prepare(`UPDATE ${table} SET group_name=?,revision=revision+1,updated_at=?,updated_by=? WHERE group_name=? COLLATE NOCASE`).run(name,t,user,current.name);
 });
 // Drag and drop of whole groups: put the group just before `beforeId` (or last) and renumber all groups.
 const moveGroup=db.transaction((id,body,user)=>{
  const current=db.prepare('SELECT * FROM contact_directory_groups WHERE id=?').get(Number(id));
  if(!current||current.revision!==Number(body?.revision))conflict();
  const ids=db.prepare('SELECT id FROM contact_directory_groups WHERE id<>? ORDER BY sort_order,id').all(current.id).map(r=>r.id);
  const before=body?.beforeId==null?-1:ids.indexOf(Number(body.beforeId));
  if(body?.beforeId!=null&&before<0)conflict();
  ids.splice(before<0?ids.length:before,0,current.id);
  const setSort=db.prepare('UPDATE contact_directory_groups SET sort_order=? WHERE id=?');
  ids.forEach((groupId,i)=>setSort.run(i+1,groupId));
  db.prepare('UPDATE contact_directory_groups SET updated_at=?,updated_by=? WHERE id=?').run(stamp(),user,current.id);
 });
 function removeGroup(id,revision){
  const current=db.prepare('SELECT * FROM contact_directory_groups WHERE id=?').get(Number(id));
  if(!current||current.revision!==Number(revision))conflict();
  const count=db.prepare('SELECT COUNT(*) AS n FROM contact_directory_contacts WHERE group_name=? COLLATE NOCASE').get(current.name).n;
  const codes=db.prepare('SELECT COUNT(*) AS n FROM contact_directory_codes WHERE group_name=? COLLATE NOCASE').get(current.name).n;
  if(count||codes)fail(`This group still has ${[count&&`${count} contact${count===1?'':'s'}`,codes&&`${codes} code${codes===1?'':'s'}`].filter(Boolean).join(' and ')}. Delete or move them first.`);
  db.prepare('DELETE FROM contact_directory_groups WHERE id=?').run(current.id);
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
  placeCodes();
  return {skipped:false,contacts:contacts.length,codes:codes.length,linked:owners.filter(i=>i>=0).length};
 });
 return {list,listAccounts,insertAccount,update,insertContact,insertCode,remove,importData,move:(id,body,user,kind='contact')=>{moveRow(kind,id,body,user);return list();},addGroup,moveGroup:(id,body,user)=>{moveGroup(id,body,user);return list();},renameGroup:(id,body,user)=>{renameGroup(id,body,user);return list();},removeGroup};
}

// Contact is narrower than Admin: only the server owner (Lake) and Supervisors.
function contactAccess(db,user,access){
 const owners=require('./serverOwners');
 if(!access)return false;
 if(access.isServerOwner||owners.isOwner(user))return true;
 const me=readEmployees(db).find(e=>e.id===access.employeeId);
 if(!me||me.accountDisabled)return false;
 if(owners.isOwner(String(me.loginId||'')))return true;
 const normalize=require('../public/employee-positions').normalize;
 return normalize(me.position)==='Supervisor';
}
// Account (saved site passwords) is narrower still: only the server owner (Lake).
function accountAccess(db,user,access){
 const owners=require('./serverOwners');
 if(!access)return false;
 if(access.isServerOwner||owners.isOwner(user))return true;
 const me=readEmployees(db).find(e=>e.id===access.employeeId);
 return Boolean(me&&!me.accountDisabled&&owners.isOwner(String(me.loginId||'')));
}
function registerContactDirectory(app,{db,directory=createContactDirectory({db})}){
 // Mounted under /employee-admin-api so it inherits that API's sign-in, disabled-account,
 // admin/business-manager access check and the "hr" (Admin) page permission.
 const who=req=>String(req.employeeAdmin?.email||req.employeeAdmin?.uid||'');
 // Directory responses carry the Account rows only for the owner.
 const withAccounts=(req,result)=>{if(!result||typeof result!=='object'||!Array.isArray(result.contacts))return result;const ok=accountAccess(db,req.employeeAdmin,req.employeeAccess);return {...result,canManageAccounts:ok,accounts:ok?directory.listAccounts():[]};};
 const handle=fn=>(req,res)=>{res.set('Cache-Control','private, no-store');try{res.json(withAccounts(req,fn(req)));}catch(error){if(error?.status)return res.status(error.status).json({error:error.message});console.error('Contact directory error:',String(error?.message||'').slice(0,160));res.status(500).json({error:'Contact directory is unavailable right now.'});}};
 const json=express.json({limit:'8kb'});
 // Runs after the /employee-admin-api sign-in and Admin access check.
 app.get('/employee-admin-api/contacts/access',(req,res)=>{res.set('Cache-Control','private, no-store');res.json({canAccess:contactAccess(db,req.employeeAdmin,req.employeeAccess)});});
 app.use('/employee-admin-api/contacts',(req,res,next)=>{if(contactAccess(db,req.employeeAdmin,req.employeeAccess))return next();res.set('Cache-Control','private, no-store');res.status(403).json({error:'Only Lake and Supervisors can open Contact.'});});
 app.use('/employee-admin-api/contacts/account',(req,res,next)=>{if(accountAccess(db,req.employeeAdmin,req.employeeAccess))return next();res.set('Cache-Control','private, no-store');res.status(403).json({error:'Only Lake can open Account.'});});
 app.post('/employee-admin-api/contacts/account',json,handle(req=>{directory.insertAccount(req.body,who(req));return directory.list();}));
 app.get('/employee-admin-api/contacts',handle(()=>directory.list()));
 app.patch('/employee-admin-api/contacts/:kind(contact|code|account)/:id(\\d+)',json,handle(req=>directory.update(req.params.kind,req.params.id,req.body,who(req))));
 app.post('/employee-admin-api/contacts/:kind(contact|code|account)/:id(\\d+)/move',json,handle(req=>directory.move(req.params.id,req.body,who(req),req.params.kind)));
 app.post('/employee-admin-api/contacts/group',json,handle(req=>directory.addGroup(req.body,who(req))));
 app.post('/employee-admin-api/contacts/group/:id(\\d+)',json,handle(req=>directory.renameGroup(req.params.id,req.body,who(req))));
 app.post('/employee-admin-api/contacts/group/:id(\\d+)/move',json,handle(req=>directory.moveGroup(req.params.id,req.body,who(req))));
 app.post('/employee-admin-api/contacts/group/:id(\\d+)/delete',json,handle(req=>directory.removeGroup(req.params.id,req.body?.revision)));
 app.post('/employee-admin-api/contacts/contact',json,handle(req=>{directory.insertContact(req.body,who(req));return directory.list();}));
 app.post('/employee-admin-api/contacts/code',json,handle(req=>{directory.insertCode(req.body,who(req));return directory.list();}));
 app.delete('/employee-admin-api/contacts/:kind(contact|code|account)/:id(\\d+)',handle(req=>directory.remove(req.params.kind,req.params.id,req.query.revision)));
 // POST forms of edit and delete: the api.mufcapp.net proxy only allows GET/POST/OPTIONS in CORS preflights,
 // so the www page uses these.
 app.post('/employee-admin-api/contacts/:kind(contact|code|account)/:id(\\d+)',json,handle(req=>directory.update(req.params.kind,req.params.id,req.body,who(req))));
 app.post('/employee-admin-api/contacts/:kind(contact|code|account)/:id(\\d+)/delete',json,handle(req=>directory.remove(req.params.kind,req.params.id,req.body?.revision)));
 return directory;
}

module.exports={contactAccess,accountAccess,autoLink,employeeByName,createContactDirectory,registerContactDirectory,parseCode,parseContacts,matchCodes,formatPhone,GROUPS};
