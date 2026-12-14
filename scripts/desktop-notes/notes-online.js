// MUFC 2.3.0: Notes are read from and saved to the MUFC server (/notes-book).
// Every signed-in employee reads the shared notebook; the server allows only the
// owner account to save. Without a connection or sign-in, the copy bundled with
// this client is shown read-only, as before.
(()=>{
 let revision=0;
 const bundled=async()=>(await window.mufcDesktop.notes()).notebook;
 async function load(){
  try{
   const response=await fetch('/notes-book',{cache:'no-store'}),data=await response.json();
   if(!response.ok)throw Error(data.error||'Notes server HTTP '+response.status);
   revision=Number(data.revision)||0;
   // Before the first online save the server has no notebook; start from the bundled copy.
   return {online:true,canEdit:Boolean(data.canEdit),notebook:data.notebook||await bundled(),updatedBy:data.updatedBy||''};
  }catch(error){return {online:false,canEdit:false,notebook:await bundled(),error:error.message};}
 }
 async function save(notebook){
  const response=await fetch('/notes-book',{method:'POST',cache:'no-store',headers:{'Content-Type':'application/json'},body:JSON.stringify({baseRevision:revision,notebook})});
  let data={};try{data=await response.json();}catch{}
  if(!response.ok)throw Error(data.error||'Notes server HTTP '+response.status);
  revision=Number(data.revision)||revision;return data.notebook;
 }
 window.NotesOnline={load,save};
})();
