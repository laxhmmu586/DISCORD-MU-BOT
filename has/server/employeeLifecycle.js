// Create or change a Firebase sign-in for an employee, or delete an employee together with
// their Firebase sign-in, from the People profile. Only the server owner (Lake) can do these.
// A deletion keeps a snapshot in employee_deletions so the profile can be restored by hand;
// a deleted Firebase sign-in cannot be restored.
const fail=(message,status=400)=>{throw Object.assign(Error(message),{status});};
const normal=value=>String(value||'').trim().toLowerCase();
const EMAIL=/^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/;
function firebaseMessage(error){
 const code=String(error?.response?.data?.error?.message||'');
 if(code.startsWith('EMAIL_EXISTS'))return Object.assign(Error('This email already has a Firebase account. Use Pending accounts to link it instead.'),{status:409});
 if(code.startsWith('INVALID_EMAIL'))return Object.assign(Error('Enter a valid email address.'),{status:400});
 if(code.startsWith('WEAK_PASSWORD'))return Object.assign(Error('Choose a stronger password (at least 8 characters).'),{status:400});
 return Object.assign(Error('Firebase is unavailable. Nothing was changed; please retry.'),{status:502});
}
function registerEmployeeLifecycle(app,{store,accessFor,rows,view,onChange=()=>{},directory}){
 const db=store.db;
 db.exec('CREATE TABLE IF NOT EXISTS employee_deletions(id INTEGER PRIMARY KEY,employee_id TEXT NOT NULL,snapshot TEXT NOT NULL,firebase TEXT NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL);CREATE TABLE IF NOT EXISTS employee_account_create_audit(id INTEGER PRIMARY KEY,uid TEXT NOT NULL,employee_id TEXT NOT NULL,email TEXT NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL);CREATE TABLE IF NOT EXISTS employee_account_change_audit(id INTEGER PRIMARY KEY,uid TEXT NOT NULL,employee_id TEXT NOT NULL,old_email TEXT NOT NULL,new_email TEXT NOT NULL,password_changed INTEGER NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL)');
 const has=name=>!!db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?").get(name);
 const actor=req=>req.employeeAdmin.email||req.employeeAdmin.uid;
 const resolve=id=>store.resolveId?.(id)||id;
 const links=()=>has('employee_accounts')?db.prepare('SELECT uid,employee_id,provider FROM employee_accounts').all():[];
 const busy=new Set();
 function target(req,id){
  const access=accessFor(req.employeeAdmin);
  if(!access||access.mode!=='admin'||!access.isServerOwner)fail('Only Lake can create or change sign-in accounts or delete employees.',403);
  const all=rows(),row=all.find(value=>value.id===id);
  if(!row)fail('Employee not found. Reload the page.',404);
  if(row.id===access.employeeId||row.isServerOwner||row.isAdministrator||row.createdForOrganization)fail('This profile cannot be changed here.',403);
  return {access,all,row};
 }
 // Firebase users that belong to this employee: linked sign-ins, plus unlinked
 // users whose email is this employee's login or email address.
 async function accountsFor(row){
  const all=links(),mine=new Set(all.filter(link=>resolve(link.employee_id)===row.id).map(link=>link.uid)),others=new Set(all.filter(link=>resolve(link.employee_id)!==row.id).map(link=>link.uid));
  const emails=[normal(row.loginId),normal(row.email)].filter(Boolean),{ADMIN_EMAILS}=require('./employees');
  return (await directory.list(true)).filter(user=>mine.has(user.uid)||!others.has(user.uid)&&emails.includes(normal(user.email))&&!ADMIN_EMAILS.has(normal(user.email)));
 }
 const handle=fn=>async(req,res)=>{try{res.json(await fn(req));}catch(error){res.status(error.status||502).json({error:error.status?error.message:'Firebase is unavailable. Please retry.'});}};
 app.get('/employee-admin-api/organization/account',handle(async req=>{
  const {row}=target(req,String(req.query.id||''));
  // Always a fresh list: a cached one could say there is no sign-in while create-account finds one.
  return {id:row.id,accounts:(await accountsFor(row)).map(({uid,email,providers,disabled})=>({uid,email,providers,disabled})),suggestedEmail:row.loginId||row.email||row.companyEmail||''};
 }));
 app.post('/employee-admin-api/organization/create-account',handle(async req=>{
  const body=req.body||{},{row}=target(req,String(body.id||''));
  const email=String(body.email||'').trim().toLowerCase(),password=String(body.password||'');
  if(!EMAIL.test(email)||email.length>254)fail('Enter a valid email address.');
  if(password.length<8||password.length>128)fail('The password must be 8 to 128 characters.');
  if(busy.has(row.id))fail('This employee is already being updated. Please retry.',409);busy.add(row.id);
  try{
   if((await accountsFor(row)).length)fail('This employee already has a sign-in account.',409);
   if(rows().some(person=>person.id!==row.id&&[normal(person.loginId),normal(person.email)].includes(email)))fail('Another employee already uses this email.',409);
   let uid;try{uid=await directory.create({email,password,displayName:row.name||''});}catch(error){throw firebaseMessage(error);}
   try{
    const at=new Date().toISOString();
    db.transaction(()=>{db.prepare('INSERT INTO employee_accounts VALUES(?,?,?,?)').run(uid,row.id,'password',at);db.prepare('INSERT INTO employee_account_create_audit(uid,employee_id,email,actor,at) VALUES(?,?,?,?,?)').run(uid,row.id,email,actor(req),at);})();
   }catch(error){await directory.remove(uid).catch(()=>{});throw Object.assign(Error('The account could not be linked. Nothing was changed; please retry.'),{status:500});}
   try{onChange();}catch{}
   return {created:true,email,uid};
  }finally{busy.delete(row.id);}
 }));
 // Change the email and/or password of a sign-in this employee already has. The Firebase user stays the
 // same, so the profile link and history stay too.
 app.post('/employee-admin-api/organization/update-account',handle(async req=>{
  const body=req.body||{},{row}=target(req,String(body.id||'')),{ADMIN_EMAILS}=require('./employees');
  const uid=String(body.uid||''),email=normal(body.email),password=String(body.password||'');
  if(!EMAIL.test(email)||email.length>254)fail('Enter a valid email address.');
  if(password&&(password.length<8||password.length>128))fail('The password must be 8 to 128 characters.');
  if(ADMIN_EMAILS.has(email))fail('An administrator sign-in cannot be assigned to this employee.',403);
  if(busy.has(row.id))fail('This employee is already being updated. Please retry.',409);busy.add(row.id);
  try{
   const accounts=await accountsFor(row),user=accounts.find(account=>account.uid===uid);
   if(!user)fail('This sign-in account no longer belongs to this employee. Reload the page.',409);
   const old=normal(user.email),emailChanged=email!==old,providers=user.providers||[];
   if(ADMIN_EMAILS.has(old))fail('This profile cannot be changed here.',403);
   if(!emailChanged&&!password)fail('Change the email or enter a new password.');
   if(emailChanged&&store.get().employees.some(person=>resolve(person.id)!==row.id&&[normal(person.loginId),normal(person.email)].includes(email)))fail('Another employee already uses this email.',409);
   // A Google (or other outside) login cannot follow to another email: it becomes an email and password sign-in.
   const outside=providers.filter(provider=>provider!=='password');
   if(emailChanged&&!password&&providers.length&&!providers.includes('password'))fail('This is a Google login. Enter a new password to change its email.');
   const removeProviders=emailChanged?outside:[];
   try{await directory.update(uid,{...(emailChanged?{email}:{}),...(password?{password}:{}),removeProviders});}catch(error){throw firebaseMessage(error);}
   try{require('./pbbAuth').disconnectUser(uid);}catch{}
   let previousRevision,revision;
   try{
    db.transaction(()=>{
     const at=new Date().toISOString(),data=JSON.parse(db.prepare('SELECT data FROM pbb_employees WHERE singleton=1').get().data);previousRevision=revision=data.revision;
     // An account found by email only is linked now: after the change its email may no longer match the profile.
     db.prepare('INSERT OR IGNORE INTO employee_accounts VALUES(?,?,?,?)').run(uid,row.id,providers.includes('google.com')&&!removeProviders.length?'google.com':'password',at);
     if(removeProviders.length)db.prepare("UPDATE employee_accounts SET provider='password' WHERE uid=?").run(uid);
     const mine=emailChanged&&old?data.employees.filter(person=>resolve(person.id)===row.id&&normal(person.loginId)===old):[];
     if(mine.length){for(const person of mine)person.loginId=email;data.revision=++revision;data.updatedAt=at;data.updatedBy=actor(req);db.prepare('UPDATE pbb_employees SET data=? WHERE singleton=1').run(JSON.stringify(data));}
     db.prepare('INSERT INTO employee_account_change_audit(uid,employee_id,old_email,new_email,password_changed,actor,at) VALUES(?,?,?,?,?,?,?)').run(uid,row.id,old,email,password?1:0,actor(req),at);
    })();
   }catch(error){console.error('[employee-lifecycle] profile not updated after a sign-in change',row.id,error);throw Object.assign(Error('The sign-in was changed, but the employee profile could not be updated. Reload the page and check it.'),{status:500});}
   try{onChange();}catch{}
   return {updated:true,uid,email,emailChanged,passwordChanged:Boolean(password),previousRevision,revision};
  }finally{busy.delete(row.id);}
 }));
 app.post('/employee-admin-api/organization/delete',handle(async req=>{
  const body=req.body||{},{all,row}=target(req,String(body.id||''));
  if(body.revision!==store.get().revision)fail('Employee data changed. Reload before deleting.',409);
  if(normal(body.confirmName)!==normal(row.name))fail('Type the employee’s full name to confirm.');
  const memberships=has('employee_membership_reporting')?db.prepare('SELECT 1 FROM employee_membership_reporting WHERE manager_id=?').get(row.id):null;
  if(all.some(person=>person.id!==row.id&&person.reportsTo===row.id)||memberships)fail('Reassign this employee’s direct reports before deleting them.',409);
  if(busy.has(row.id))fail('This employee is already being updated. Please retry.',409);busy.add(row.id);
  try{
   const accounts=await accountsFor(row);
   // Remote first: if Firebase fails part-way, the employee stays and the delete can be retried.
   for(const user of accounts){try{await directory.remove(user.uid);}catch(error){if(!String(error?.response?.data?.error?.message||'').startsWith('USER_NOT_FOUND'))throw firebaseMessage(error);}try{require('./pbbAuth').disconnectUser(user.uid);}catch{}}
   const uids=accounts.map(user=>user.uid);
   db.transaction(()=>{
    const data=JSON.parse(db.prepare('SELECT data FROM pbb_employees WHERE singleton=1').get().data),merged=has('employee_profile_merges')?db.prepare('SELECT source_employee_id,target_employee_id FROM employee_profile_merges').all().filter(link=>resolve(link.source_employee_id)===row.id).map(link=>link.source_employee_id):[],ids=[row.id,...merged];
    const removed=data.employees.filter(person=>ids.includes(person.id));if(!removed.some(person=>person.id===row.id))fail('Employee no longer exists.',404);
    const avatar=has('employee_avatars')?db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?').get(row.id)?.data||'':'';
    data.employees=data.employees.filter(person=>!ids.includes(person.id));data.revision++;data.updatedAt=new Date().toISOString();data.updatedBy=actor(req);
    db.prepare('UPDATE pbb_employees SET data=? WHERE singleton=1').run(JSON.stringify(data));
    const each=(table,column,values)=>{if(has(table))for(const value of values)db.prepare(`DELETE FROM ${table} WHERE ${column}=?`).run(value);};
    each('employee_reporting','employee_id',ids);each('employee_organization_nodes','employee_id',ids);each('employee_membership_reporting','employee_id',ids);each('employee_permission_overrides','employee_id',ids);each('employee_avatars','employee_id',ids);each('employee_account_status_users','employee_id',ids);each('employee_profile_merges','target_employee_id',[row.id]);each('employee_profile_merges','source_employee_id',ids);
    each('employee_accounts','employee_id',ids);each('employee_accounts','uid',uids);
    // Contact page links to this profile are cleared (the contact rows themselves stay).
    for(const table of ['contact_directory_contacts','contact_directory_codes'])if(has(table))for(const id of ids)db.prepare(`UPDATE ${table} SET employee_id=NULL WHERE employee_id=?`).run(id);
    if(has('notification_tokens'))for(const uid of uids)db.prepare('UPDATE notification_tokens SET enabled=0 WHERE uid=?').run(uid);
    if(has('approval_push_outbox'))for(const uid of uids)db.prepare("UPDATE approval_push_outbox SET status='suppressed' WHERE uid=? AND status='pending'").run(uid);
    db.prepare('INSERT INTO employee_deletions(employee_id,snapshot,firebase,actor,at) VALUES(?,?,?,?,?)').run(row.id,JSON.stringify({employees:removed,avatar}),JSON.stringify(accounts.map(({uid,email})=>({uid,email}))),actor(req),data.updatedAt);
   })();
   try{onChange();}catch{}
   return {...view(accessFor(req.employeeAdmin)),deletedId:row.id,deletedAccounts:accounts.length};
  }finally{busy.delete(row.id);}
 }));
}
module.exports={registerEmployeeLifecycle};
