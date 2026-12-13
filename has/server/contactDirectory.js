// Contact directory for the Admin > Contact page.
// Reads the MU STAFF Google Sheet (CODE + CONTACT tabs) with the server's service account.
// SECURITY: the CODE tab also stores passwords. Only the whitelisted columns below are ever
// copied out of the raw rows; raw values are never cached, logged or returned.
const SHEET_ID=process.env.CONTACT_DIRECTORY_SHEET_ID||'1ZEgDgtGL0r9BzXITikpHOYEGhx1TsxZNVODKtD0f_cw';
const CODE_GID=Number(process.env.CONTACT_DIRECTORY_CODE_GID||1964783098);
const CONTACT_GID=Number(process.env.CONTACT_DIRECTORY_CONTACT_GID||1323624717);
const CACHE_MS=5*60*1000,MIN_REFRESH_MS=30*1000;
// '密码' is read only for employee rows (header row → first fully blank row); the computer/email
// password rows below the list are never read. Never log these values.
const CODE_COLUMNS={'部门':'department','姓名':'name','工号':'employeeId','密码':'password','级别':'level','工作组':'workGroup','PBB LOG':'pbbLog'};

const clean=value=>String(value??'').replace(/\s+/g,' ').trim().replace(/\s*-\s*$/,'').trim();
function formatPhone(value){
 const text=clean(value);if(!text)return '';
 let digits=text.replace(/\D/g,'');if(digits.length===11&&digits[0]==='1')digits=digits.slice(1);
 return digits.length===10?`${digits.slice(0,3)}-${digits.slice(3,6)}-${digits.slice(6)}`:text;
}
const isEmail=value=>/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
const isWorkEmail=value=>/@hallmark-aviation\.com$/i.test(value);
const tokens=name=>String(name||'').toLowerCase().replace(/[^a-z\s]/g,' ').split(/\s+/).filter(Boolean);

function parseCode(rows){
 const headerIndex=rows.findIndex(row=>(row||[]).some(cell=>clean(cell)==='工号'));
 if(headerIndex<0)throw Error('CODE tab header not found');
 const columns=[];
 (rows[headerIndex]||[]).forEach((cell,index)=>{const key=CODE_COLUMNS[clean(cell)];if(key)columns.push([index,key]);});
 const out=[];
 for(const row of rows.slice(headerIndex+1)){
  if(!row||!row.some(cell=>clean(cell)))break; // first fully blank row ends the employee list
  const record={department:'',name:'',employeeId:'',password:'',level:'',workGroup:'',pbbLog:false};
  for(const [index,key] of columns){const value=clean(row[index]);record[key]=key==='pbbLog'?/^true$/i.test(value):value;}
  if(record.employeeId||record.name)out.push(record);
 }
 return out;
}

function parseContacts(rows){
 // rows come from columns C:F → [name, phone, email, email]
 const contacts=[];let title='',cluster=0,blank=true;
 for(const raw of rows){
  const cells=[0,1,2,3].map(i=>clean(raw?.[i]));
  if(!cells.some(Boolean)){if(!blank){cluster++;title='';}blank=true;continue;}
  blank=false;
  const [name,phone,...emails]=cells;
  if(name&&!phone&&!emails.some(Boolean)&&name===name.toUpperCase()&&/[A-Z]{3}/.test(name)){title=name;continue;}
  let group=title?title.charAt(0)+title.slice(1).toLowerCase():'Staff',display=name;
  const prefix=name.match(/^(bagroom|cbs)\s+(.+)$/i);
  if(prefix){group=prefix[1].toLowerCase()==='cbs'?'CBS':'Bagroom';display=prefix[2];}
  const valid=emails.filter(isEmail);
  contacts.push({name:display,group,cluster,phone:formatPhone(phone),personalEmail:valid.find(e=>!isWorkEmail(e))||'',workEmail:valid.find(isWorkEmail)||'',employees:[]});
 }
 return contacts;
}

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
 let client=providedSheets||null,cache=null,pending=null,lastForced=0;
 const sheets=()=>{if(client)return client;const {google}=require('googleapis');const auth=new google.auth.GoogleAuth({credentials:{client_email:process.env.GOOGLE_CLIENT_EMAIL,private_key:process.env.GOOGLE_PRIVATE_KEY?.replace(/\\n/g,'\n')},scopes:['https://www.googleapis.com/auth/spreadsheets.readonly']});client=google.sheets({version:'v4',auth});return client;};
 async function fetchDirectory(){
  const api=sheets();
  const meta=await api.spreadsheets.get({spreadsheetId:SHEET_ID,fields:'sheets.properties(sheetId,title)'});
  const titleFor=gid=>{const sheet=meta.data.sheets.find(s=>s.properties.sheetId===gid);if(!sheet)throw Error('Sheet tab '+gid+' not found');return "'"+sheet.properties.title.replace(/'/g,"''")+"'";};
  const [code,contact]=await Promise.all([
   api.spreadsheets.values.get({spreadsheetId:SHEET_ID,range:titleFor(CODE_GID)+'!A:Z'}),
   api.spreadsheets.values.get({spreadsheetId:SHEET_ID,range:titleFor(CONTACT_GID)+'!C:F'})
  ]);
  const employees=parseCode(code.data.values||[]);
  const contacts=parseContacts(contact.data.values||[]);
  const matched=matchEmployees(contacts,employees);
  return {syncedAt:new Date(now()).toISOString(),contacts,employees,stats:{contacts:contacts.length,employees:employees.length,matched}};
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
 return {get};
}

function registerContactDirectory(app,{directory=createContactDirectory()}={}){
 // Mounted under /employee-admin-api so it inherits that API's sign-in, disabled-account,
 // admin/business-manager access check and the "hr" (Admin) page permission.
 app.get('/employee-admin-api/contacts',async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{res.json(await directory.get({refresh:req.query.refresh==='1'}));}
  catch(error){console.error('Contact directory unavailable:',error?.code||'',String(error?.message||'').slice(0,160));res.status(502).json({error:'Contact directory is unavailable right now.'});}
 });
 return directory;
}

module.exports={createContactDirectory,registerContactDirectory,parseCode,parseContacts,matchEmployees,formatPhone};
