(() => {
  const $=id=>document.getElementById(id);
  const escape=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const base=()=>(window.MU_API_BASE||'https://api.mufcapp.net').replace(/\/$/,'');
  let user=null,data=null,view='contacts',busy=false;

  // Sidebar drawer (same behaviour as the Admin page)
  const mobile=matchMedia('(max-width:760px)'),sidebar=$('hr-sidebar'),menu=document.querySelector('.menu-toggle'),scrim=document.querySelector('.sidebar-scrim');
  function drawer(open){document.body.classList.toggle('sidebar-open',open);menu.setAttribute('aria-expanded',String(open));scrim.hidden=!open;sidebar.inert=mobile.matches&&!open;if(open)sidebar.querySelector('a').focus();}
  menu.onclick=()=>drawer(!document.body.classList.contains('sidebar-open'));scrim.onclick=()=>{drawer(false);menu.focus();};mobile.addEventListener('change',()=>drawer(false));drawer(false);
  document.addEventListener('keydown',event=>{if(event.key==='Escape')drawer(false);});
  $('hr-date').textContent=new Intl.DateTimeFormat('en-US',{timeZone:'America/Los_Angeles',weekday:'short',month:'short',day:'numeric'}).format(new Date());

  // Tabs
  function select(next){view=next;for(const [tab,panel,name] of [['contacts-tab','contacts-panel','contacts'],['ids-tab','ids-panel','ids']]){const on=name===view;$(tab).setAttribute('aria-selected',String(on));$(tab).tabIndex=on?0:-1;$(panel).hidden=!on;}}
  $('contacts-tab').onclick=()=>select('contacts');$('ids-tab').onclick=()=>select('ids');
  document.querySelector('.hr-view-tabs').addEventListener('keydown',event=>{if(!['ArrowLeft','ArrowRight'].includes(event.key))return;const next=view==='contacts'?'ids':'contacts';select(next);$(next==='contacts'?'contacts-tab':'ids-tab').focus();});

  const status=(text,error=false)=>{$('contact-status').textContent=text;$('contact-status').classList.toggle('is-error',error);};
  const telHref=phone=>'tel:'+String(phone).replace(/[^\d+]/g,'');
  const query=()=>$('contact-search').value.trim().toLowerCase();
  const matches=(q,...values)=>!q||values.some(value=>String(value??'').toLowerCase().includes(q)||(/\d/.test(q)&&String(value??'').replace(/\D/g,'').includes(q.replace(/\D/g,''))&&q.replace(/\D/g,'').length>=3));

  const muted='<span class="contact-muted">—</span>';
  const editCell=(sheet,row,field,label,value,html)=>`<td data-label="${label}" class="contact-editable" data-sheet="${sheet}" data-row="${row}" data-field="${field}" data-value="${escape(value)}" title="Click to edit">${html||muted}<span class="contact-edit-hint" aria-hidden="true">✎</span></td>`;
  function renderContacts(q){
    const host=$('contact-groups');
    const rows=data.contacts.filter(c=>matches(q,c.name,c.phone,c.personalEmail,c.workEmail,c.group,...c.employees.map(e=>e.employeeId)));
    const groups=new Map();for(const c of rows){if(!groups.has(c.group))groups.set(c.group,[]);groups.get(c.group).push(c);}
    const mail=v=>v?`<a href="mailto:${escape(v)}">${escape(v)}</a>`:'<span class="contact-muted">—</span>';
    let body='';
    for(const [group,list] of groups){
      body+=`<tr class="contact-group-row"><th colspan="5">${escape(group)} <span>${list.length}</span></th></tr>`;
      body+=list.map(c=>`<tr>${editCell('contact',c.row,'name','Name',c.name,escape(c.name))}${editCell('contact',c.row,'phone','Phone',c.phone,c.phone?`<a href="${escape(telHref(c.phone))}">${escape(c.phone)}</a>`:'')}${editCell('contact',c.row,'personalEmail','Email',c.personalEmail,c.personalEmail?mail(c.personalEmail):'')}${editCell('contact',c.row,'workEmail','HAS Email',c.workEmail,c.workEmail?mail(c.workEmail):'')}<td data-label="Code">${c.employees.length?c.employees.map(e=>`<strong>${escape(e.employeeId)}</strong>`).join(', '):'<span class="contact-muted">—</span>'}</td></tr>`).join('');
    }
    if(!rows.length)body='<tr><td colspan="5" class="contact-muted">No contacts match your search.</td></tr>';
    host.innerHTML=`<table class="contact-table"><thead><tr><th>Name</th><th>Phone</th><th>Email</th><th>HAS Email</th><th>Code</th></tr></thead><tbody>${body}</tbody></table>`;
  }
  function renderIds(q){
    const rows=data.employees.filter(e=>matches(q,e.name,e.employeeId,e.level,e.workGroup,e.department));
    $('ids-body').innerHTML=rows.length?rows.map(e=>`<tr>${editCell('code',e.row,'name','Name',e.name,escape(e.name))}${editCell('code',e.row,'employeeId','Code',e.employeeId,e.employeeId?`<strong>${escape(e.employeeId)}</strong>`:'')}${editCell('code',e.row,'password','Password',e.password,e.password?`<span class="contact-pw"><code class="contact-pw-text">${escape(e.password)}</code><button type="button" class="contact-pw-copy" data-copy="${data.employees.indexOf(e)}" aria-label="Copy password">Copy</button></span>`:'')}${editCell('code',e.row,'level','Level',e.level,escape(e.level))}${editCell('code',e.row,'workGroup','Work group',e.workGroup,escape(e.workGroup))}${editCell('code',e.row,'department','Department',e.department,escape(e.department))}<td data-label="PBB log"><label class="contact-pbb-toggle"><input type="checkbox" data-sheet="code" data-row="${e.row}" data-field="pbbLog" ${e.pbbLog?'checked':''} aria-label="PBB log for ${escape(e.name||e.employeeId)}"></label></td></tr>`).join(''):'<tr><td colspan="7" class="contact-muted">No codes match your search.</td></tr>';
  }
  function render(){
    if(!data)return;const q=query();
    $('contact-count').textContent=data.stats.contacts;$('employee-count').textContent=data.stats.employees;$('matched-count').textContent=data.stats.matched;
    const when=new Intl.DateTimeFormat('en-US',{timeZone:'America/Los_Angeles',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}).format(new Date(data.syncedAt));
    $('contact-synced').textContent='Synced from Google Sheets · '+when+(data.stale?' (offline copy)':'');
    renderContacts(q);renderIds(q);
  }
  $('contact-search').oninput=render;
  $('ids-body').addEventListener('click',async event=>{
    const copy=event.target.closest('.contact-pw-copy');
    if(copy){const row=data?.employees[Number(copy.dataset.copy)];if(!row)return;try{await navigator.clipboard.writeText(row.password);copy.textContent='Copied';}catch{copy.textContent='Copy failed';}setTimeout(()=>{copy.textContent='Copy';},1500);}
  });

  // Inline editing → PATCH /employee-admin-api/contacts/cell (writes one Google Sheet cell)
  const findRecord=(sheet,row)=>(sheet==='code'?data.employees:data.contacts).find(r=>r.row===row);
  async function saveCell(sheet,row,field,value,expected){
    const response=await fetch(base()+'/employee-admin-api/contacts/cell',{method:'PATCH',cache:'no-store',headers:{...(window.workspaceHeaders?.()||{}),Authorization:'Bearer '+await user.getIdToken(),'Content-Type':'application/json'},body:JSON.stringify({sheet,row,field,value,expected})});
    const result=await response.json().catch(()=>({}));
    if(response.ok)return;
    if(response.status===409){status('The Google Sheet was changed by someone else — reloaded the latest data. / 表格已被他人修改，已刷新',true);await load(true,true);throw Object.assign(Error('conflict'),{handled:true});}
    if(result.code==='sheet_read_only')throw Error('No edit permission on the Google Sheet (the service account must be an Editor). / 没有表格编辑权限');
    if(response.status===403)throw Error('You do not have permission to edit contacts.');
    throw Error(result.error||'Could not save the change.');
  }
  function flash(sheet,row,field){const cell=document.querySelector(`[data-sheet="${sheet}"][data-row="${row}"][data-field="${field}"]`);const target=cell?.closest('td')||cell;if(target){target.classList.add('is-saved');setTimeout(()=>target.classList.remove('is-saved'),1600);}}
  function edit(td){
    if(td.querySelector('input'))return;
    const {sheet,field}=td.dataset,row=Number(td.dataset.row),original=td.dataset.value;
    const input=document.createElement('input');input.className='contact-edit-input';input.value=original;input.maxLength=200;input.setAttribute('aria-label','Edit '+td.dataset.label?.toLowerCase());
    if(/email/i.test(field))input.type='email';
    td.replaceChildren(input);input.focus();input.select();
    let done=false;
    const finish=async save=>{
      if(done)return;done=true;
      const value=input.value.trim();
      if(!save||value===original){render();return;}
      td.classList.add('is-saving');input.disabled=true;status('Saving…');
      try{await saveCell(sheet,row,field,value,original);const record=findRecord(sheet,row);if(record)record[field]=field==='phone'?formatPhone(value):value;status('');render();flash(sheet,row,field);}
      catch(error){if(!error.handled){status(error.message,true);render();}}
    };
    input.addEventListener('keydown',event=>{if(event.key==='Enter'){event.preventDefault();finish(true);}if(event.key==='Escape'){event.preventDefault();event.stopPropagation();finish(false);}});
    input.addEventListener('blur',()=>finish(true));
  }
  const formatPhone=value=>{let d=String(value).replace(/\D/g,'');if(d.length===11&&d[0]==='1')d=d.slice(1);return d.length===10?`${d.slice(0,3)}-${d.slice(3,6)}-${d.slice(6)}`:String(value).trim();};
  for(const host of [$('contact-groups'),$('ids-body')]){
    host.addEventListener('click',event=>{if(event.target.closest('a,button,input'))return;const td=event.target.closest('td.contact-editable');if(td&&user&&data)edit(td);});
    host.addEventListener('change',async event=>{
      const box=event.target.closest('input[type=checkbox][data-field]');if(!box)return;
      const row=Number(box.dataset.row),value=box.checked;box.disabled=true;status('Saving…');
      try{await saveCell('code',row,'pbbLog',value,!value);const record=findRecord('code',row);if(record)record.pbbLog=value;status('');flash('code',row,'pbbLog');}
      catch(error){box.checked=!value;if(!error.handled)status(error.message,true);}
      finally{box.disabled=false;}
    });
  }

  async function load(refresh=false,keepStatus=false){
    if(!user||busy)return;busy=true;$('contact-refresh').disabled=true;if(!keepStatus)status(refresh?'Refreshing…':'Loading contacts…');
    try{
      const response=await fetch(base()+'/employee-admin-api/contacts'+(refresh?'?refresh=1':''),{cache:'no-store',headers:{...(window.workspaceHeaders?.()||{}),Authorization:'Bearer '+await user.getIdToken()}});
      const result=await response.json().catch(()=>({}));
      if(response.status===403)throw Error('You do not have permission to view contacts.');
      if(!response.ok)throw Error(result.error||'Contacts are unavailable.');
      data=result;if(!keepStatus)status('');render();
    }catch(error){status(error.message,true);}
    finally{busy=false;$('contact-refresh').disabled=false;}
  }
  $('contact-refresh').onclick=()=>load(true);

  function start(){
    if(!window.firebase?.apps?.length){$('contact-status').innerHTML='Sign in to view contacts. <a href="/login.html">Sign in →</a>';return;}
    const accountScript=document.createElement('script');accountScript.src='/flight-account.js?v=20261101-hr-account';document.head.append(accountScript);
    firebase.auth().onAuthStateChanged(current=>{user=current;data=null;$('contact-groups').replaceChildren();$('ids-body').replaceChildren();if(!user){$('contact-status').innerHTML='Sign in to view contacts. <a href="/login.html">Sign in →</a>';return;}load();});
  }
  if(document.readyState==='complete')start();else window.addEventListener('load',start,{once:true});
})();
