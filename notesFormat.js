(function(root,factory){const api=factory();if(typeof module==='object'&&module.exports)module.exports=api;else root.NotesFormat=api;})(typeof globalThis!=='undefined'?globalThis:this,()=>{
 const color=v=>typeof v==='string'&&/^#[0-9a-f]{6}$/i.test(v);
 function validImage(value){
  if(typeof value!=='string'||value.length>14*1024*1024)return false;
  return /^data:image\/png;base64,iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$/.test(value)||/^data:image\/jpeg;base64,\/9j\/[A-Za-z0-9+/]*={0,2}$/.test(value);
 }
 function validate(marks,body){
  if(marks===undefined)return [];if(!Array.isArray(marks)||marks.length>2000)throw Error('Too many note marks.');
  const ids=new Set();return marks.map(m=>{
   if(!m||typeof m.id!=='string'||!m.id||m.id.length>100||ids.has(m.id))throw Error('Invalid mark ID.');ids.add(m.id);
   if(!Number.isInteger(m.start)||!Number.isInteger(m.end)||m.start<0||m.end<=m.start||m.end>body.length)throw Error('Invalid mark range.');
   if(!['color','highlight','annotation','image'].includes(m.type))throw Error('Invalid mark type.');
   if(m.type==='image'?!validImage(m.value):m.type==='annotation'?(typeof m.value!=='string'||!m.value.trim()||m.value.length>5000):!color(m.value))throw Error('Invalid mark value.');
   return {id:m.id,start:m.start,end:m.end,type:m.type,value:m.value};
  });
 }
 // Keep marks anchored as text changes. Replacing an entire marked passage removes its marks.
 function rebase(marks,before,after){
  if(before===after)return marks||[];let start=0;while(start<before.length&&start<after.length&&before[start]===after[start])start++;
  let end=before.length,next=after.length;while(end>start&&next>start&&before[end-1]===after[next-1]){end--;next--;}
  const delta=next-end;return (marks||[]).flatMap(m=>{
   if(m.end<=start)return [{...m}];if(m.start>=end)return [{...m,start:m.start+delta,end:m.end+delta}];
   if(m.type==='image'||(m.start>=start&&m.end<=end))return [];
   const a=m.start<start?m.start:next,b=m.end>end?m.end+delta:start;
   return b>a?[{...m,start:a,end:b}]:[];
  });
 }
 return {validate,rebase,validImage};
});