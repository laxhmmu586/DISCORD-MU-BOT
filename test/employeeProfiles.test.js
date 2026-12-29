const test=require('node:test'),assert=require('node:assert/strict'),Database=require('better-sqlite3'),sharp=require('sharp');
const {openEmployeeDatabase}=require('../has/server/employeeDatabase'),{createProfileStore,registerProfiles}=require('../has/server/employeeProfiles');
const seed=[{id:'one',name:'TEST EMPLOYEE',nickname:'Test',eid:'00123',email:'employee@gmail.com',phone:'555',discordId:'',attach:true,detach:false,spotter:true},{id:'two',name:'SECOND EMPLOYEE',nickname:'Second',eid:'00456',email:'second@example.com',phone:'',discordId:'',attach:false,detach:false,spotter:false}];
const google={uid:'google-one',email:'Employee@Gmail.com',provider:'google.com',emailVerified:true};
function fixture(t){const legacy=new Database(':memory:'),employees=openEmployeeDatabase(legacy,{seed}),profiles=createProfileStore(employees);t.after(()=>{employees.close();legacy.close();});return {employees,profiles};}
function confirm(profiles,user=google){const preview=profiles.status(user);return profiles.link(user,{revision:preview.revision,eid:preview.profile.eid});}

test('Flights logo eligibility includes additional LAX/MU memberships and clears when membership is removed',t=>{
 const {profiles,employees}=fixture(t);assert.equal(confirm(profiles).profile.canOpenFlights,true);
 const change=(station,account,additionalAccounts=[])=>{const data=employees.get();for(const scope of [{station,account},...additionalAccounts])if(!data.accounts.some(a=>a.station===scope.station&&a.account===scope.account))data.accounts.push(scope);Object.assign(data.employees[0],{station,account,additionalAccounts});employees.save(data,{email:'lake@mu.com'});return profiles.status(google).profile;};
 assert.equal(change('SFO','MU').canOpenFlights,false);
 assert.equal(change('LAX','CZ').canOpenFlights,false);
 assert.equal(change('LAX','CZ',[{station:'LAX',account:'MU'}]).canOpenFlights,true);
 assert.equal(change('LAX','CZ').canOpenFlights,false);
});

test('profile displays affiliation and PBB credentials but cannot self-grant or change them',async t=>{
 const {profiles,employees}=fixture(t),ready=confirm(profiles);assert.equal(ready.profile.station,'LAX');assert.equal(ready.profile.account,'MU');
 for(const [key,value] of Object.entries({station:'SFO',account:'XX',pbbId:'PBB-123',pbbExpiry:'2099-12-31'}))await assert.rejects(profiles.update(google,{revision:ready.revision,[key]:value}),/Only nickname/);
 const list=employees.get();list.employees[0].pbbId='TEST-PBB';list.employees[0].pbbExpiry='2026-10-20';list.employees[0].station='SFO';list.employees[0].account='XX';employees.save(list,{email:'lake@mu.com'});
 const p=profiles.status(google).profile;assert.equal(p.station,'SFO');assert.equal(p.account,'XX');assert.equal(p.pbbId,'TEST-PBB');assert.equal(p.pbbExpiry,'2026-10-20');
});
test('Profile saves a normalized US phone number to the shared employee database',async t=>{
 const {profiles,employees}=fixture(t),ready=confirm(profiles);const saved=await profiles.update(google,{revision:ready.revision,phone:'+1 (626) 889 1216'});assert.equal(saved.profile.phone,'626-889-1216');assert.equal(employees.get().employees[0].phone,'626-889-1216');
});
test('@mu.com external employees do not need an employee record or EID confirmation',t=>{
 const {profiles,employees}=fixture(t);for(const provider of ['password','google.com'])assert.deepEqual(profiles.status({...google,uid:'external',email:'External@MU.COM',provider}),{state:'external',account:{name:'External',email:'external@mu.com',avatar:''}});
 assert.equal(employees.db.prepare('SELECT COUNT(*) AS count FROM employee_accounts').get().count,0);
 assert.equal(profiles.status({...google,email:'external@mu.com.attacker.example'}).state,'select_account');
});
test('verified email matches case insensitively, requires confirmation and persists UID association after email edits',async t=>{
 const {profiles,employees}=fixture(t);assert.equal(profiles.linked(google),undefined);assert.equal(profiles.status(google).state,'confirm');const ready=confirm(profiles);assert.equal(ready.state,'ready');
 const changed=await profiles.update(google,{revision:ready.revision,nickname:'New nickname',phone:'12345',email:'new@example.com'});assert.equal(changed.profile.nickname,'New nickname');assert.equal(employees.get().employees[0].email,'new@example.com');assert.equal(profiles.status(google).state,'ready');assert.equal(createProfileStore(employees).status(google).profile.email,'new@example.com');
 const record=employees.get().employees[0];assert.equal(record.eid,undefined);assert.equal(record.name,'TEST EMPLOYEE');assert.equal(record.attach,true);
});
test('retired EID cannot discover or claim another employee account',t=>{
 const {profiles}=fixture(t),other={...google,uid:'other',email:'other@gmail.com'};
 assert.equal(profiles.preview(other,'00123').state,'select_account');
 assert.throws(()=>profiles.link(other,{eid:'00123',revision:profiles.status(other).revision}),/administrator/);
 assert.equal(Object.hasOwn(profiles.status(google).profile,'eid'),false);
});

test('unverified identities, edits to protected fields and stale changes cannot alter employee data',async t=>{
 const {profiles,employees}=fixture(t);assert.throws(()=>profiles.status({...google,emailVerified:false}),/verified/);const ready=confirm(profiles);
 await assert.rejects(profiles.update(google,{revision:ready.revision,name:'CHANGED'}),/Only nickname/);
 await assert.rejects(profiles.update(google,{revision:0,nickname:'stale'}),/changed/);
 await assert.rejects(profiles.update(google,{revision:ready.revision,email:'second@example.com'}),/already used/);
 await assert.rejects(profiles.update(google,{revision:ready.revision,nickname:'x'.repeat(61)}),/nicknames/);
 await assert.rejects(profiles.update({...google,uid:'stranger'},{revision:ready.revision,nickname:'attack'}),/Link/);
 assert.equal(employees.get().employees[0].name,'TEST EMPLOYEE');assert.equal(employees.get().revision,ready.revision);
});
test('avatars are decoded, normalized, persisted separately from admin saves, and removable',async t=>{
 const {profiles,employees}=fixture(t);let ready=confirm(profiles);const bytes=await sharp({create:{width:400,height:300,channels:3,background:'#2478ab'}}).png().toBuffer();
 ready=await profiles.update(google,{revision:ready.revision,avatar:'data:image/png;base64,'+bytes.toString('base64')});assert.match(ready.profile.avatar,/^data:image\/jpeg;base64,/);const meta=await sharp(Buffer.from(ready.profile.avatar.split(',')[1],'base64')).metadata();assert.equal(meta.width,256);assert.equal(meta.height,256);
 employees.save(employees.get(),{email:'admin@example.com'});assert.equal(profiles.status(google).profile.avatar,ready.profile.avatar);
 await assert.rejects(profiles.update(google,{revision:employees.get().revision,avatar:'data:image/svg+xml;base64,AAAA'}),/Choose/);
 await assert.rejects(profiles.update(google,{revision:employees.get().revision,avatar:'data:image/png;base64,AAAA'}),/valid image/);
 ready=await profiles.update(google,{revision:employees.get().revision,avatar:''});assert.equal(ready.profile.avatar,'');
});
test('an @mu.com login changes only its own photo, without an employee record',async t=>{
 const {profiles,employees}=fixture(t),external={uid:'mu-one',email:'Sample@mu.com',provider:'password'},other={uid:'mu-two',email:'other@mu.com',provider:'password'},before=employees.get().revision;
 const avatar='data:image/png;base64,'+(await sharp({create:{width:400,height:300,channels:3,background:'#2478ab'}}).png().toBuffer()).toString('base64');
 const saved=await profiles.update(external,{avatar});assert.match(saved.account.avatar,/^data:image\/jpeg;base64,/);assert.equal(saved.profile,undefined);
 assert.equal(profiles.status(external).account.avatar,saved.account.avatar);assert.equal(profiles.status(other).account.avatar,'');
 for(const body of [{},{nickname:'X'},{avatar,nickname:'X'}])await assert.rejects(profiles.update(external,body),/Only the profile photo/);
 await assert.rejects(profiles.update(external,{avatar:'data:image/png;base64,AAAA'}),/valid image/);
 assert.throws(()=>profiles.selectAccount(external,{revision:before,station:'LAX',account:'MU'}),/unavailable/);
 const {lookupPeople}=require('../cbsAvatars'),shown=lookupPeople(employees,['sample@mu.com','Sample','other@mu.com']);assert.deepEqual(shown.avatars,{'sample@mu.com':saved.account.avatar,Sample:saved.account.avatar});
 assert.equal(employees.get().revision,before);assert.equal(employees.db.prepare('SELECT COUNT(*) AS count FROM employee_accounts').get().count,0);
 assert.equal((await profiles.update(external,{avatar:''})).account.avatar,'');assert.deepEqual(lookupPeople(employees,['sample@mu.com']).avatars,{});
});
test('EID enumeration is limited and deleted employee identities fail closed',t=>{
 const {profiles,employees}=fixture(t);for(let i=0;i<5;i++)assert.equal(profiles.preview({...google,email:'unknown@gmail.com'},'999').state,'select_account');assert.throws(()=>profiles.preview({...google,email:'unknown@gmail.com'},'00123'),error=>error.status===429);
 confirm(profiles);const data=employees.get();data.employees.shift();employees.save(data,{email:'admin@example.com'});assert.equal(profiles.linked(google),undefined);assert.throws(()=>profiles.status(google),/unavailable/);
});
test('profile HTTP API requires auth and returns conflicts without overwriting data',async t=>{
 const express=require('express'),app=express(),{employees}=fixture(t);app.use(express.json());registerProfiles(app,{employees,authenticate:async req=>{if(req.headers.authorization!=='Bearer fixture')throw Error('invalid');return google;}});
 const server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));t.after(()=>server.close());const base='http://127.0.0.1:'+server.address().port;
 assert.equal((await fetch(base+'/profile-api')).status,401);assert.equal((await fetch(base+'/profile-api/workspace')).status,401);const headers={Authorization:'Bearer fixture','Content-Type':'application/json'};const preview=await (await fetch(base+'/profile-api',{headers})).json();assert.equal(preview.state,'confirm');
 assert.equal((await fetch(base+'/profile-api/workspace',{headers})).status,403);const linked=await fetch(base+'/profile-api/link',{method:'POST',headers,body:JSON.stringify({revision:preview.revision,eid:preview.profile.eid})});assert.equal(linked.status,200);const workspace=await (await fetch(base+'/profile-api/workspace',{headers})).json();assert.deepEqual(workspace.accounts,[{station:'LAX',account:'MU'}]);assert.deepEqual(Object.keys(workspace).sort(),['accounts','main']);
 const stale=await fetch(base+'/profile-api',{method:'POST',headers,body:JSON.stringify({revision:0,nickname:'wrong'})});assert.equal(stale.status,409);assert.equal(employees.get().employees[0].nickname,'Test');
});


test('legacy registration uses account selection and ignores EID and role grants',t=>{
 const {profiles,employees}=fixture(t),user={...google,uid:'new-user',email:'new@gmail.com'};
 const preview=profiles.preview(user,'00123');
 const ready=profiles.register(user,{revision:preview.revision,station:'LAX',account:'MU',eid:'00123',position:'Manager',attach:true});
 const row=employees.get().employees.find(row=>row.id===ready.profile.id);
 assert.equal(row.position,'Agent');assert.equal(row.attach,false);assert.equal(Object.hasOwn(row,'eid'),false);
 assert.notEqual(row.id,'one');assert.equal(row.loginId,user.email);
});

test('account-only setup creates a UID-linked Agent without employee ID or contact fields',t=>{
 const {profiles,employees}=fixture(t),user={...google,uid:'account-only',email:'new-account@gmail.com'};
 const setup=profiles.status(user);assert.equal(setup.state,'select_account');
 assert.throws(()=>profiles.selectAccount({...user,emailVerified:false},{revision:setup.revision,station:'LAX',account:'MU'}),/verified/);
 assert.throws(()=>profiles.selectAccount(user,{revision:setup.revision,station:'HQ',account:'HQ'}),/existing Main Account/);
 assert.throws(()=>profiles.selectAccount(user,{revision:0,station:'LAX',account:'MU'}),/changed/);
 const saved=profiles.selectAccount(user,{revision:setup.revision,station:'LAX',account:'MU'});assert.equal(saved.state,'ready');assert.equal(saved.profile.eid,undefined);
 const row=employees.get().employees.find(e=>e.id===saved.profile.id);assert.equal(row.position,'Agent');assert.equal(row.loginId,user.email);assert.equal(row.email,'');assert.equal(row.phone,'');assert.equal(row.attach,false);
 assert.equal(profiles.selectAccount(user,{station:'LAX',account:'MU'}).profile.id,row.id);
});
test('account selection links only an email-matched employee, never another employee by ID',t=>{
 const {profiles,employees}=fixture(t);assert.throws(()=>profiles.selectAccount(google,{revision:employees.get().revision,station:'LAX',account:'CZ'}),/assigned to your employee record/);const saved=profiles.selectAccount(google,{revision:employees.get().revision,station:'LAX',account:'MU',eid:'999'});assert.equal(saved.profile.id,'one');assert.equal(employees.get().employees.length,2);
});

test('Form navigation visibility is based on the saved employee role',t=>{const {profiles,employees}=fixture(t);confirm(profiles);for(const [position,expected] of [['Agent',false],['Lead',true],['Supervisor',true],['Duty Manager',true]]){const current=employees.get();current.employees[0].position=position;employees.save(current,{email:'lake@mu.com'});assert.equal(profiles.status(google).profile.canViewForm,expected);}});
