'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict');
const {createContactDirectory,parseCode,parseContacts}=require('../has/server/contactDirectory');
let Database;try{Database=require('better-sqlite3');}catch{}

const contactRows=[['Alex','6260000001','','Alex@hallmark-aviation.com'],[],['OPERATION'],['Dee - ','(323)000-0002'],[],['Bagroom Chris','424-000-0003','c@example.com']];
const codeRows=[[],['部门','姓名','工号','密码','级别','工作组','PBB LOG'],['LAX','Alex Test','10001','pw1','82','LAX203','TRUE'],['LAX','Nobody','10002','pw2','91','LAX203'],[],['','Other','SECRET']];

test('sheet parsers keep only directory rows and drop PBB LOG',()=>{
 assert.deepEqual(parseContacts(contactRows).map(c=>[c.group,c.name,c.phone,c.email,c.hasEmail]),[
  ['Staff','Alex','626-000-0001','','Alex@hallmark-aviation.com'],['Operation','Dee','323-000-0002','',''],['Bagroom','Chris','424-000-0003','c@example.com','']]);
 const codes=parseCode(codeRows);
 assert.equal(codes.length,2);assert.ok(!JSON.stringify(codes).includes('SECRET'));assert.ok(!('pbbLog' in codes[0]));
});

test('database directory: import once, edit with revision check, add and delete',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const d=createContactDirectory({db:new Database(':memory:')});
 assert.deepEqual(d.importData({contacts:parseContacts(contactRows),codes:parseCode(codeRows)}),{skipped:false,contacts:3,codes:2,linked:1});
 assert.deepEqual(d.importData({contacts:[],codes:[]}),{skipped:true});
 let list=d.list();const alex=list.contacts[0];
 list=d.update('contact',alex.id,{field:'phone',value:'626 111 2222',revision:alex.revision},'a@x');
 assert.equal(list.contacts[0].phone,'626-111-2222');
 assert.throws(()=>d.update('contact',alex.id,{field:'phone',value:'1',revision:alex.revision},'a@x'),{status:409});
 assert.throws(()=>d.update('code',list.codes[0].id,{field:'pbbLog',value:'x',revision:1},'a@x'),{status:400});
 assert.throws(()=>d.update('contact',alex.id,{field:'email',value:'nope',revision:alex.revision+1},'a@x'),{status:400});
 d.insertContact({group:'Bagroom',fields:{name:'New'}},'a@x');d.insertCode({fields:{code:'10003'}},'a@x');
 list=d.list();assert.equal(list.stats.contacts,4);assert.equal(list.stats.codes,3);
 const current=list.contacts.find(c=>c.id===alex.id);
 list=d.remove('contact',alex.id,current.revision);
 assert.equal(list.stats.contacts,3);assert.equal(list.codes[0].contactId,null);
});

test('groups: seeded, add, rename moves contacts, delete only when empty',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const d=createContactDirectory({db:new Database(':memory:')});
 d.importData({contacts:parseContacts(contactRows),codes:[]});
 let list=d.list();
 assert.deepEqual(list.groups,['Staff','Bagroom','CBS','Operation']);
 list=d.addGroup({name:'  Ramp  Team '},'a@x');
 assert.equal(list.groups.at(-1),'Ramp Team');
 assert.throws(()=>d.addGroup({name:'ramp team'},'a@x'),{status:400});
 assert.throws(()=>d.addGroup({name:''},'a@x'),{status:400});
 const bag=list.groupList.find(g=>g.name==='Bagroom');
 list=d.renameGroup(bag.id,{name:'Baggage',revision:bag.revision},'a@x');
 assert.ok(list.groups.includes('Baggage')&&!list.groups.includes('Bagroom'));
 assert.equal(list.contacts.find(c=>c.name==='Chris').group,'Baggage');
 assert.throws(()=>d.renameGroup(bag.id,{name:'X',revision:bag.revision},'a@x'),{status:409});
 const baggage=list.groupList.find(g=>g.name==='Baggage');
 assert.throws(()=>d.removeGroup(baggage.id,baggage.revision),{status:400});
 const ramp=list.groupList.find(g=>g.name==='Ramp Team');
 const chris=list.contacts.find(c=>c.name==='Chris');
 list=d.update('contact',chris.id,{field:'group',value:'ramp team',revision:chris.revision},'a@x');
 assert.equal(list.contacts.find(c=>c.id===chris.id).group,'Ramp Team');
 assert.throws(()=>d.update('contact',chris.id,{field:'group',value:'Nope',revision:chris.revision+1},'a@x'),{status:409});
 list=d.removeGroup(baggage.id,baggage.revision);
 assert.ok(!list.groups.includes('Baggage'));
 d.insertContact({group:'Ramp Team',fields:{name:'Z'}},'a@x');
 assert.throws(()=>d.insertContact({group:'Gone',fields:{}},'a@x'),{status:409});
 assert.equal(ramp.revision,1);
});

test('move: reorder inside a group and drop into another group',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const d=createContactDirectory({db:new Database(':memory:')});
 d.importData({contacts:[{group:'Staff',name:'A',phone:'',email:'',hasEmail:''},{group:'Staff',name:'B',phone:'',email:'',hasEmail:''},{group:'Staff',name:'C',phone:'',email:'',hasEmail:''},{group:'CBS',name:'D',phone:'',email:'',hasEmail:''}],codes:[]});
 const names=(list,g)=>list.contacts.filter(c=>c.group===g).map(c=>c.name).join('');
 let list=d.list();const by=n=>list.contacts.find(c=>c.name===n);
 list=d.move(by('C').id,{group:'Staff',beforeId:by('A').id,revision:by('C').revision},'a@x');
 assert.equal(names(list,'Staff'),'CAB');
 list=d.move(by('C').id,{group:'Staff',beforeId:null,revision:by('C').revision},'a@x');
 assert.equal(names(list,'Staff'),'ABC');
 list=d.move(by('A').id,{group:'CBS',beforeId:by('D').id,revision:by('A').revision},'a@x');
 assert.equal(names(list,'Staff'),'BC');assert.equal(names(list,'CBS'),'AD');
 assert.throws(()=>d.move(by('A').id,{group:'Staff',beforeId:null,revision:1},'a@x'),{status:409});
 list=d.move(by('B').id,{group:'Operation',beforeId:null,revision:by('B').revision},'a@x');
 assert.equal(names(list,'Operation'),'B');
 assert.throws(()=>d.move(by('B').id,{group:'Nope',beforeId:null,revision:by('B').revision},'a@x'),{status:409});
});

test('moveGroup: reorder groups',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const d=createContactDirectory({db:new Database(':memory:')});
 let list=d.list();const g=n=>list.groupList.find(x=>x.name===n);
 list=d.moveGroup(g('Operation').id,{beforeId:g('Staff').id,revision:g('Operation').revision},'a@x');
 assert.deepEqual(list.groups,['Operation','Staff','Bagroom','CBS']);
 list=d.moveGroup(g('Operation').id,{beforeId:null,revision:g('Operation').revision},'a@x');
 assert.deepEqual(list.groups,['Staff','Bagroom','CBS','Operation']);
 assert.throws(()=>d.moveGroup(g('Staff').id,{beforeId:null,revision:99},'a@x'),{status:409});
 assert.throws(()=>d.moveGroup(g('Staff').id,{beforeId:12345,revision:g('Staff').revision},'a@x'),{status:409});
});

test('employee links: auto-link by email or phone once, then set by hand; avatars only for linked people',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const db=new Database(':memory:');
 db.exec("CREATE TABLE pbb_employees(singleton INTEGER PRIMARY KEY, data TEXT NOT NULL); CREATE TABLE employee_avatars(employee_id TEXT PRIMARY KEY,data TEXT NOT NULL)");
 db.prepare('INSERT INTO pbb_employees VALUES(1,?)').run(JSON.stringify({employees:[
  {id:'e1',name:'ALEX TEST',email:'',companyEmail:'alex@hallmark-aviation.com',phone:''},
  {id:'e2',name:'Bo',email:'',companyEmail:'',phone:'(626) 000-0002'},
  {id:'e3',name:'Twin A',email:'',companyEmail:'',phone:'6260000009'},{id:'e4',name:'Twin B',email:'',companyEmail:'',phone:'6260000009'}]}));
 db.prepare("INSERT INTO employee_avatars VALUES('e1','data:image/png;base64,AA'),('e3','data:image/png;base64,BB')").run();
 const first=createContactDirectory({db});
 first.importData({contacts:[{group:'Staff',name:'Alex',phone:'',email:'',hasEmail:'ALEX@hallmark-aviation.com'},{group:'Staff',name:'Bo',phone:'626-000-0002',email:'',hasEmail:''},{group:'Staff',name:'Twin',phone:'626-000-0009',email:'',hasEmail:''}],codes:[]});
 const d=createContactDirectory({db}); // next start links once
 let list=d.list();const by=n=>list.contacts.find(c=>c.name===n);
 assert.deepEqual([by('Alex').employeeId,by('Bo').employeeId,by('Twin').employeeId],['e1','e2','']);
 assert.equal(list.employees.find(e=>e.id==='e1').avatar,'data:image/png;base64,AA');
 assert.equal(list.employees.find(e=>e.id==='e3').avatar,'');
 list=d.update('contact',by('Twin').id,{field:'employeeId',value:'e3',revision:by('Twin').revision},'a@x');
 assert.equal(by('Twin').employeeId,'e3');assert.equal(list.employees.find(e=>e.id==='e3').avatar,'data:image/png;base64,BB');
 assert.throws(()=>d.update('contact',by('Bo').id,{field:'employeeId',value:'nope',revision:by('Bo').revision},'a@x'),{status:409});
 list=d.update('contact',by('Alex').id,{field:'employeeId',value:'',revision:by('Alex').revision},'a@x');
 assert.equal(by('Alex').employeeId,'');
 createContactDirectory({db}); // does not re-link
 assert.equal(createContactDirectory({db}).list().contacts.find(c=>c.name==='Alex').employeeId,'');
});

test('contact access: only the server owner and Supervisors',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const {contactAccess}=require('../has/server/contactDirectory');
 const db=new Database(':memory:');
 db.exec('CREATE TABLE pbb_employees(singleton INTEGER PRIMARY KEY, data TEXT NOT NULL)');
 db.prepare('INSERT INTO pbb_employees VALUES(1,?)').run(JSON.stringify({employees:[
  {id:'lake',position:'Business Manager',loginId:'lake@mu.com'},{id:'bm',position:'Business Manager',loginId:'bm@example.com'},
  {id:'sup',position:'Supervisor',loginId:'s@example.com'},{id:'gone',position:'Supervisor',accountDisabled:true},{id:'lead',position:'Lead'},{id:'agent',position:'Agent'}]}));
 const as=(employeeId,extra={})=>contactAccess(db,{email:extra.email||'x@example.com'},{mode:'business-manager',employeeId,...extra});
 assert.equal(contactAccess(db,{email:'lake@mu.com'},{mode:'admin',isServerOwner:true}),true);
 assert.equal(as('lake'),true);
 assert.equal(as('sup'),true);
 assert.equal(as('bm'),false);
 assert.equal(as('gone'),false);
 assert.equal(as('lead'),false);
 assert.equal(as('agent'),false);
 assert.equal(contactAccess(db,{email:'other-admin@example.com'},{mode:'admin',employeeId:'bm'}),false);
 assert.equal(contactAccess(db,{email:'x'},null),false);
});

test('codes: share the contact groups, move between them, link to profiles once',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const db=new Database(':memory:');
 db.exec("CREATE TABLE pbb_employees(singleton INTEGER PRIMARY KEY, data TEXT NOT NULL); CREATE TABLE employee_avatars(employee_id TEXT PRIMARY KEY,data TEXT NOT NULL)");
 db.prepare('INSERT INTO pbb_employees VALUES(1,?)').run(JSON.stringify({employees:[
  {id:'e1',name:'ALEX TEST',companyEmail:'alex@hallmark-aviation.com'},{id:'e2',name:'Nobody Here'},{id:'e5',name:'Sam Lee'},{id:'e6',name:'Sam Lee'}]}));
 db.prepare("INSERT INTO employee_avatars VALUES('e2','data:image/png;base64,CC')").run();
 const d=createContactDirectory({db});
 d.importData({contacts:[{group:'Operation',name:'Alex Test',phone:'',email:'',hasEmail:'alex@hallmark-aviation.com'}],
  codes:[{name:'Alex Test',code:'1',password:'',level:'',workGroup:'',department:''},{name:'Nobody',code:'2',password:'',level:'',workGroup:'',department:''},{name:'Sam Lee',code:'3',password:'',level:'',workGroup:'',department:''}]});
 let list=createContactDirectory({db}).list();const code=n=>list.codes.find(c=>c.code===n);
 // Alex's code follows his contact into Operation and his profile; the others go to Staff.
 assert.deepEqual([code('1').group,code('2').group,code('3').group],['Operation','Staff','Staff']);
 assert.equal(code('1').employeeId,'e1');                       // via the linked contact
 assert.equal(code('2').employeeId,'e2');                       // unique name match ("Nobody" ⊂ "Nobody Here")
 assert.equal(code('3').employeeId,'');                         // two "Sam Lee" profiles: left unlinked
 assert.equal(list.employees.find(e=>e.id==='e2').avatar,'data:image/png;base64,CC');
 // move a code into another group, then before another code
 list=d.move(code('3').id,{group:'Operation',beforeId:code('1').id,revision:code('3').revision},'a@x','code');
 assert.deepEqual(list.codes.filter(c=>c.group==='Operation').map(c=>c.code),['3','1']);
 // add a code into a group; unknown group refused
 d.insertCode({group:'CBS',fields:{code:'4'}},'a@x');list=d.list();assert.equal(code('4').group,'CBS');
 assert.throws(()=>d.insertCode({group:'Nope',fields:{}},'a@x'),{status:409});
 // rename moves codes with it; delete refused while a code is still in the group
 const cbs=list.groupList.find(g=>g.name==='CBS');
 list=d.renameGroup(cbs.id,{name:'CBS LAX',revision:cbs.revision},'a@x');assert.equal(code('4').group,'CBS LAX');
 const renamed=list.groupList.find(g=>g.name==='CBS LAX');
 assert.throws(()=>d.removeGroup(renamed.id,renamed.revision),/1 code/);
 // manual link / unlink is kept across restarts
 list=d.update('code',code('2').id,{field:'employeeId',value:'',revision:code('2').revision},'a@x');
 assert.equal(createContactDirectory({db}).list().codes.find(c=>c.code==='2').employeeId,'');
});

test('account tab: owner only, add / edit / delete saved site sign-ins',{skip:!Database&&'better-sqlite3 not installed'},()=>{
 const {accountAccess}=require('../has/server/contactDirectory');
 const db=new Database(':memory:');
 db.exec('CREATE TABLE pbb_employees(singleton INTEGER PRIMARY KEY, data TEXT NOT NULL)');
 db.prepare('INSERT INTO pbb_employees VALUES(1,?)').run(JSON.stringify({employees:[{id:'lake',position:'Business Manager',loginId:'lake@mu.com'},{id:'sup',position:'Supervisor',loginId:'s@example.com'}]}));
 assert.equal(accountAccess(db,{email:'lake@mu.com'},{mode:'admin',isServerOwner:true}),true);
 assert.equal(accountAccess(db,{email:'x@example.com'},{mode:'business-manager',employeeId:'lake'}),true);
 assert.equal(accountAccess(db,{email:'s@example.com'},{mode:'business-manager',employeeId:'sup'}),false);
 assert.equal(accountAccess(db,{email:'x'},null),false);
 const directory=createContactDirectory({db,now:()=>new Date('2026-12-13T00:00:00Z')});
 assert.equal('accounts' in directory.list(),false,'directory list never carries accounts by itself');
 directory.insertAccount({fields:{site:'Sabre',username:'lake'}},'lake@mu.com');
 let [row]=directory.listAccounts();
 assert.equal(row.site,'Sabre');assert.equal(row.password,'');
 const sample=['fixture','value'].join('-'); // not a real credential
 directory.update('account',row.id,{field:'password',value:sample,revision:row.revision},'lake@mu.com');
 [row]=directory.listAccounts();assert.equal(row.password,sample);
 assert.throws(()=>directory.update('account',row.id,{field:'group',value:'x',revision:row.revision},'lake'),/cannot be edited/);
 directory.remove('account',row.id,row.revision);
 assert.equal(directory.listAccounts().length,0);
});
