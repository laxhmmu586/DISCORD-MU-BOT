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
