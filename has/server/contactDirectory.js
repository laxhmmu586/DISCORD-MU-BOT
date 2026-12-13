// Contact directory for the Admin > Contact page.
// Reads (and edits single cells of) the MU STAFF Google Sheet (CODE + CONTACT tabs) with the
// server's service account.
// SECURITY: the CODE tab also stores computer/email passwords below the employee list. Only the
// whitelisted columns of the employee rows (header row → first fully blank row) are ever read or
// written; cell values are never logged.
const express=require('express');
const SHEET_ID=process.env.CONTACT_DIRECTORY_SHEET_ID||'1ZEgDgtGL0r9BzXITikpHOYEGhx1TsxZNVODKtD0f_cw';
const CODE_GID=Number(process.env.CONTACT_DIRECTORY_CODE_GID||1964783098);
const CONTACT_GID=Number(process.env.CONTACT_DIRECTORY_CONTACT_GID||1323624717);
const CACHE_MS=5*60*1000,MIN_REFRESH_MS=30*1000,MAX_VALUE=200;
const CODE_COLUMNS={'部门':'department','姓名':'name','工号':'employeeId','密码':'password','级别':'level','工作组':'workGroup','PBB LOG':'pbbLog'};
const CONTACT_FIELDS=['name','phone','personalEmail','workEmail'];
const CONTACT_FIRST_COLUMN=2; // values are read from C:F

const clean=value=>String(value??'').replace(/\s+/g,' ').trim().replace(/\s*-\s*$/,'').trim();
function formatPhone(value){
 const text=clean(value);if(!text)return '';
 let digits=text.replace(/\D/g,'');if(digits.length===11&&digits[0]==='1')digits=digits.slice(1);
 return digits.length===10?`${digits.slice(0,3)}-${digits.slice(3,6)}-${digits.slice(6)}`:text;
}
const isEmail=value=>/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
const isWorkEmail=value=>/@hallmark-aviation\.com$/i.test(value);
const tokens=name=>String(name||'').toLowerCase().replace(/[^a-z\s]/g,' ').split(/\s+/).filter(Boolean);
const letter=index=>{let s='';index++;while(index>0){const m=(index-1)%26;s=String.fromCharCode(65+m)+s;index=Math.floor((index-1)/26);}return s;};
const fail=(message,status=400,code)=>{throw Object.assign(Error(message),{status,code});};

function parseCode(rows){
 const headerIndex=rows.findIndex(row=>(row||[]).some(cell=>clean(cell)==='工号'));
 if(headerIndex<0)throw Error('CODE tab header not found');
 const columns={};
 (rows[headerIndex]||[]).forEach((cell,index)=>{const key=CODE_COLUMNS[clean(cell)];if(key&&!(key in columns))columns[key]=index;});
 const out=[];
 for(let i=headerIndex+1;i<rows.length;i++){
  const row=rows[i];
  if(!row||!row.some(cell=>clean(cell)))break; // first fully blank row ends the employee list
  const record={row:i+1,department:'',name:'',employeeId:'',password:'',level:'',workGroup:'',pbbLog:false};
  for(const [key,index] of Object.entries(columns)){const value=clean(row[index]);record[key]=key==='pbbLog'?/^true$/i.test(value):value;}
  out.push(record);
 }
 return {employees:out,columns};
}

function parseContacts(rows){
 // rows come from columns C:F → [name, phone, email, email]
 const contacts=[];let title='',cluster=0,blank=true;
 rows.forEach((raw,index)=>{
  const cells=[0,1,2,3].map(i=>clean(raw?.[i]));
  if(!cells.some(Boolean)){if(!blank){cluster++;title='';}blank=true;return;}
  blank=false;
  const [name,phone,...emails]=cells;
  if(name&&!phone&&!emails.some(Boolean)&&name===name.toUpperCase()&&/[A-Z]{3}/.test(name)){title=name;return;}
  let group=title?title.charAt(0)+title.slice(1).toLowerCase():'Staff',display=name,prefix='';
  const match=name.match(/^(bagroom|cbs)\s+(.+)$/i);
  if(match){group=match[1].toLowerCase()==='cbs'?'CBS':'Bagroom';display=match[2];prefix=name.slice(0,name.length-match[2].length);}
  const personal=emails.findIndex(e=>isEmail(e)&&!isWorkEmail(e)),work=emails.findIndex(e=>isEmail(e)&&isWorkEmail(e));
  contacts.push({row:index+1,name:display,group,cluster,phone:formatPhone(phone),personalEmail:personal<0?'':emails[personal],workEmail:work<0?'':emails[work],employees:[],
   _prefix:prefix,_emails:emails,_emailIndex:{personalEmail:personal,workEmail:work}});
 });
 return contacts;
}
const publicContact=({_prefix,_emails,_emailIndex,...rest})=>rest;

function matchEmployees(contacts,employees){
 const people=employees.map(row=>({row,set:new Set(tokens(row.name))})).filter(item=>item.set.size);
 let matched=0;
 for(const contact of contacts){
  if(contact.group!=='Staff'&&contact.group!=='Operation')continue;
  const mine=new Set(tokens(contact.name));if(!mine.size)continue;
  const hits=people.filter(({set})=>{const [small,big]=set.size<=mine.size?[set,mine]:[mine,set];return [...small].every(t=>big.has(t));});
  contact.employees=hits.map(({row})=>({employeeId:row.employeeId,level:row.level,workGroup:row.workGroup}));
  if(hits.length)matched++;
 }
 return matched;
}

function createContactDirectory({sheets:providedSheets,now=()=>Date.now()}={}){
 let client=providedSheets||null,cache=null,pending=null,lastForced=0,writes=Promise.resolve();
 const sheets=()=>{if(client)return client;const {google}=require('googleapis');const auth=new google.auth.GoogleAuth({credentials:{client_email:process.env.GOOGLE_CLIENT_EMAIL,private_key:process.env.GOOGLE_PRIVATE_KEY?.replace(/\\n/g,'\n')},scopes:['https://www.googleapis.com/auth/spreadsheets']});client=google.sheets({version:'v4',auth});return client;};
 async function titles(){
  const meta=await sheets().spreadsheets.get({spreadsheetId:SHEET_ID,fields:'sheets.properties(sheetId,title)'});
  const titleFor=gid=>{const sheet=meta.data.sheets.find(s=>s.properties.sheetId===gid);if(!sheet)throw Error('Sheet tab '+gid+' not found');return "'"+sheet.properties.title.replace(/'/g,"''")+"'";};
  return {code:titleFor(CODE_GID),contact:titleFor(CONTACT_GID)};
 }
 const readCode=async title=>parseCode((await sheets().spreadsheets.values.get({spreadsheetId:SHEET_ID,range:title+'!A:Z'})).data.values||[]);
 const readContacts=async title=>parseContacts((await sheets().spreadsheets.values.get({spreadsheetId:SHEET_ID,range:title+'!C:F'})).data.values||[]);
 async function fetchDirectory(){
  const tabs=await titles();
  const [code,contacts]=await Promise.all([readCode(tabs.code),readContacts(tabs.contact)]);
  const matched=matchEmployees(contacts,code.employees);
  return {syncedAt:new Date(now()).toISOString(),contacts:contacts.map(publicContact),employees:code.employees,stats:{contacts:contacts.length,employees:code.employees.length,matched}};
 }
 async function get({refresh=false}={}){
  const fresh=cache&&now()-cache.at<CACHE_MS;
  const force=refresh&&now()-lastForced>=MIN_REFRESH_MS;
  if(fresh&&!force)return cache.data;
  if(force)lastForced=now();
  if(!pending)pending=fetchDirectory().then(data=>{cache={at:now(),data};return data;}).finally(()=>{pending=null;});
  try{return await pending;}
  catch(error){if(cache)return {...cache.data,stale:true};throw error;}
 }
 const changed=()=>{cache=null;fail('This row was changed in the Google Sheet. The page has been refreshed.',409,'conflict');};
 async function updateCell(body){
  const sheet=body?.sheet,row=Number(body?.row),field=String(body?.field||'');
  if(!['contact','code'].includes(sheet)||!Number.isInteger(row)||row<1)fail('Invalid cell.');
  const isPbb=sheet==='code'&&field==='pbbLog';
  let value=isPbb?Boolean(body.value):String(body?.value??'').trim();
  if(!isPbb){if(value.length>MAX_VALUE)fail('Value is too long.');if(/^[=+]/.test(value))fail('Formulas are not allowed.');}
  const tabs=await titles();
  let column,write;
  if(sheet==='code'){
   if(!(field in CODE_COLUMNS_BY_KEY))fail('This field cannot be edited.');
   const {employees,columns}=await readCode(tabs.code);
   const record=employees.find(r=>r.row===row);if(!record)changed();
   if(isPbb?record.pbbLog!==Boolean(body.expected):record[field]!==clean(body.expected))changed();
   if(!(field in columns))fail('Column not found in the sheet.');
   column=letter(columns[field]);write=isPbb?(value?'TRUE':'FALSE'):value;
  }else{
   if(!CONTACT_FIELDS.includes(field))fail('This field cannot be edited.');
   const contact=(await readContacts(tabs.contact)).find(c=>c.row===row);if(!contact)changed();
   const current=field==='phone'?contact.phone:contact[field];
   const expected=field==='phone'?formatPhone(body.expected):clean(body.expected);
   if(current!==expected)changed();
   if(field==='name'){if(!value)fail('Name cannot be empty.');column='C';write=contact._prefix+value;}
   else if(field==='phone'){column='D';write=value;}
   else{
    if(value&&!isEmail(value))fail('Enter a valid email address.');
    let index=contact._emailIndex[field];
    if(index<0){const other=contact._emailIndex[field==='personalEmail'?'workEmail':'personalEmail'];const preferred=field==='personalEmail'?0:1;index=[preferred,1-preferred].find(i=>i!==other&&!contact._emails[i]);if(index===undefined)fail('No free email column on this row.');}
    column=String.fromCharCode(65+CONTACT_FIRST_COLUMN+2+index);write=value;
   }
  }
  try{await sheets().spreadsheets.values.update({spreadsheetId:SHEET_ID,range:`${sheet==='code'?tabs.code:tabs.contact}!${column}${row}`,valueInputOption:'USER_ENTERED',requestBody:{values:[[write]]}});}
  catch(error){if(Number(error?.code||error?.status)===403)fail('The server has no permission to edit the Google Sheet. Make the service account an Editor of the sheet.',403,'sheet_read_only');throw error;}
  cache=null;
  return {ok:true};
 }
 return {get,updateCell:body=>{const run=writes.then(()=>updateCell(body));writes=run.catch(()=>{});return run;}};
}
const CODE_COLUMNS_BY_KEY=Object.fromEntries(Object.values(CODE_COLUMNS).map(key=>[key,true]));

function registerContactDirectory(app,{directory=createContactDirectory()}={}){
 // Mounted under /employee-admin-api so it inherits that API's sign-in, disabled-account,
 // admin/business-manager access check and the "hr" (Admin) page permission.
 app.get('/employee-admin-api/contacts',async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{res.json(await directory.get({refresh:req.query.refresh==='1'}));}
  catch(error){console.error('Contact directory unavailable:',error?.code||'',String(error?.message||'').slice(0,160));res.status(502).json({error:'Contact directory is unavailable right now.'});}
 });
 app.patch('/employee-admin-api/contacts/cell',express.json({limit:'8kb'}),async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{res.json(await directory.updateCell(req.body));}
  catch(error){
   if(error?.status){res.status(error.status).json({error:error.message,code:error.code});return;}
   console.error('Contact directory update failed:',error?.code||'',String(error?.message||'').slice(0,160));
   res.status(502).json({error:'The Google Sheet could not be updated right now.'});
  }
 });
 return directory;
}

module.exports={createContactDirectory,registerContactDirectory,parseCode,parseContacts,matchEmployees,formatPhone};
