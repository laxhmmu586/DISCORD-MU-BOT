(() => {
  const $=id=>document.getElementById(id);
  const escape=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const base=()=>(window.MU_API_BASE||'https://api.mufcapp.net').replace(/\/$/,'')+'/employee-admin-api/contacts';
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
  const matches=(q,...values)=>!q||values.some(value=>String(value??'').toLowerCase().includes(q)||(/\d/.test(q)&&q.replace(/\D/g,'').length>=3&&String(value??'').replace(/\D/g,'').includes(q.replace(/\D/g,''))));
  const muted='<span class="contact-muted">—</span>';
  // Every editable cell carries its row id; the row's revision guards against overwriting someone else's change.
  const cell=(kind,row,field,label,html)=>`<td data-label="${label}" class="contact-editable" data-kind="${kind}" data-id="${row.id}" data-field="${field}" title="Double-click to edit">${html||muted}</td>`;
  const del=(kind,row,label)=>`<td class="contact-actions"><button type="button" class="contact-delete" data-kind="${kind}" data-id="${row.id}" aria-label="Delete ${escape(label)}" title="Delete row">×</button></td>`;
  const mail=v=>v?`<a href="mailto:${escape(v)}">${escape(v)}</a>`:'';

  // ---- avatars and links to employee profiles ----
  const initials=name=>String(name||'?').replace(/\(.*?\)/g,' ').split(/[\s,]+/).filter(Boolean).slice(0,2).map(w=>w[0]).join('').toUpperCase()||'?';
  const employeeById=id=>(data.employees||[]).find(e=>e.id===id);
  function avatarButton(c){
    const e=c.employeeId&&employeeById(c.employeeId),name=c.name||e?.name||'';
    const tone=[...String(c.employeeId||c.name||'')].reduce((n,ch)=>n+ch.charCodeAt(0),0)%4;
    const label=e?`Open ${e.name||name}'s profile (double-click to change the link)`:'Link to an employee profile';
    return `<button type="button" class="contact-avatar tone-${tone}${e?' is-linked':''}" data-contact="${c.id}" title="${escape(label)}" aria-label="${escape(label)}">${escape(initials(name))}${e?.avatar?`<img src="${escape(e.avatar)}" alt="" loading="lazy">`:''}</button>`;
  }
  document.addEventListener('error',event=>{if(event.target.matches?.('.contact-avatar img'))event.target.remove();},true);
  let picker=null;
  function closePicker(){picker?.remove();picker=null;}
  function openPicker(button){
    closePicker();
    const id=Number(button.dataset.contact),c=record('contact',id);if(!c)return;
    picker=document.createElement('div');picker.className='contact-picker';picker.setAttribute('role','dialog');picker.setAttribute('aria-label','Link to an employee profile');
    picker.innerHTML=`<input type="search" placeholder="Find an employee…" aria-label="Find an employee"><div class="contact-picker-list" role="listbox"></div>${c.employeeId?'<button type="button" class="contact-picker-unlink">Remove link</button>':''}`;
    document.body.append(picker);
    const rect=button.getBoundingClientRect();picker.style.top=(scrollY+rect.bottom+6)+'px';picker.style.left=Math.max(8,Math.min(scrollX+rect.left,scrollX+innerWidth-picker.offsetWidth-8))+'px';
    const input=picker.querySelector('input'),listHost=picker.querySelector('.contact-picker-list');
    const draw=()=>{const q=input.value.trim().toLowerCase();const rows=(data.employees||[]).filter(e=>!q||(e.name+' '+e.nickname+' '+e.position).toLowerCase().includes(q)).slice(0,40);
      listHost.innerHTML=rows.map(e=>`<button type="button" role="option" data-employee="${escape(e.id)}" aria-selected="${e.id===c.employeeId}"><span class="contact-avatar tone-${[...e.id].reduce((n,ch)=>n+ch.charCodeAt(0),0)%4}">${escape(initials(e.name))}${e.avatar?`<img src="${escape(e.avatar)}" alt="">`:''}</span><span><strong>${escape(e.name||e.nickname)}</strong><small>${escape(e.position)}</small></span></button>`).join('')||'<p class="contact-muted">No employees match.</p>';};
    draw();input.oninput=draw;input.focus();
    if(!c.name&&!input.value)input.value='';
    picker.addEventListener('click',async event=>{
      const pick=event.target.closest('[data-employee]'),unlink=event.target.closest('.contact-picker-unlink');if(!pick&&!unlink)return;
      const value=pick?pick.dataset.employee:'';closePicker();if(value===c.employeeId)return;
      status('Saving…');
      try{data=await request('POST',`/contact/${id}`,{field:'employeeId',value,revision:c.revision});status('');render();flash('contact',id,'name');}
      catch(error){if(!error.handled){status(error.message,true);render();}}
    });
    picker.addEventListener('keydown',event=>{if(event.key==='Escape'){event.stopPropagation();closePicker();button.focus();}});
  }
  document.addEventListener('pointerdown',event=>{if(picker&&!picker.contains(event.target)&&!event.target.closest('.contact-avatar'))closePicker();});
  let avatarClick=null;
  function avatarClicked(button,double){
    const c=record('contact',Number(button.dataset.contact));if(!c)return;
    if(double||!c.employeeId||!employeeById(c.employeeId)){clearTimeout(avatarClick);openPicker(button);return;}
    // wait a moment so a double-click can open the picker instead
    clearTimeout(avatarClick);avatarClick=setTimeout(()=>{location.href='/admin?person='+encodeURIComponent(c.employeeId);},260);
  }
  function renderContacts(q){
    let body='';
    const groups=data.groupList||data.groups.map(name=>({id:null,name,revision:0}));
    for(const g of groups){
      const group=g.name,all=data.contacts.filter(c=>c.group===group);
      const list=all.filter(c=>matches(q,c.name,c.phone,c.email,c.hasEmail,c.group));
      if(q&&!list.length)continue;
      body+=`<tr class="contact-group-row" data-group="${escape(group)}"><th colspan="6">${g.id?`<button type="button" class="contact-group-drag" data-group-id="${g.id}" aria-label="Move group ${escape(group)} (drag, or use the arrow keys)" title="Drag to reorder groups">⋮⋮</button>`:''}<strong class="contact-group-title"${g.id?` data-group-id="${g.id}" title="Double-click to rename"`:''}>${escape(group)}</strong> <span class="contact-group-count">${all.length}</span><div class="contact-group-actions"><button type="button" class="contact-add contact-add-inline" data-group="${escape(group)}">+ Add row</button>${g.id?`<button type="button" class="contact-group-delete" data-group-id="${g.id}" aria-label="Delete group ${escape(group)}" title="Delete group">×</button>`:''}</div></th></tr>`;
      body+=list.map(c=>`<tr data-contact-id="${c.id}" data-group="${escape(group)}"><td class="contact-drag-cell"><button type="button" class="contact-drag" data-id="${c.id}" aria-label="Move ${escape(c.name||'contact')} (drag, or use the arrow keys)" title="Drag to move">⋮⋮</button></td>${cell('contact',c,'name','Name',`<span class="contact-person">${avatarButton(c)}<span class="contact-person-name">${escape(c.name)||'<span class="contact-muted">—</span>'}</span></span>`)}${cell('contact',c,'phone','Phone',c.phone?`<a href="${escape(telHref(c.phone))}">${escape(c.phone)}</a>`:'')}${cell('contact',c,'email','Email',mail(c.email))}${cell('contact',c,'hasEmail','HAS Email',mail(c.hasEmail))}${del('contact',c,c.name||'contact')}</tr>`).join('');
    }
    if(!body)body='<tr><td colspan="6" class="contact-muted">No contacts match your search.</td></tr>';
    $('contact-groups').innerHTML=`<table class="contact-table"><thead><tr><th class="contact-drag-col"><span class="sr-only">Move</span></th><th>Name</th><th>Phone</th><th>Email</th><th>HAS Email</th><th class="contact-actions-col"><span class="sr-only">Actions</span></th></tr></thead><tbody>${body}</tbody></table><div class="contact-add-group"><button type="button" id="add-group" class="contact-add">+ Add group</button></div>`;
  }
  function renderCodes(q){
    const rows=data.codes.filter(e=>matches(q,e.name,e.code,e.level,e.workGroup,e.department));
    $('ids-body').innerHTML=rows.length?rows.map(e=>`<tr>${cell('code',e,'name','Name',escape(e.name))}${cell('code',e,'code','Code',e.code?`<strong>${escape(e.code)}</strong>`:'')}${cell('code',e,'password','Password',e.password?`<code class="contact-pw-text">${escape(e.password)}</code>`:'')}${cell('code',e,'level','Level',escape(e.level))}${cell('code',e,'workGroup','Work group',escape(e.workGroup))}${cell('code',e,'department','Department',escape(e.department))}${del('code',e,e.code||e.name||'code')}</tr>`).join(''):'<tr><td colspan="7" class="contact-muted">No codes match your search.</td></tr>';
  }
  function render(){
    if(!data)return;const q=query();
    $('contact-count').textContent=data.stats.contacts;$('employee-count').textContent=data.stats.codes;$('matched-count').textContent=data.stats.matched;
    $('contact-synced').textContent='Last updated '+(data.updatedAt?new Intl.DateTimeFormat('en-US',{timeZone:'America/Los_Angeles',month:'short',day:'numeric',hour:'numeric',minute:'2-digit'}).format(new Date(data.updatedAt)):'—');
    renderContacts(q);renderCodes(q);
  }
  $('contact-search').oninput=render;

  async function request(method,path='',body){
    let response;try{response=await fetch(base()+path,{method,cache:'no-store',headers:{...(window.workspaceHeaders?.()||{}),Authorization:'Bearer '+await user.getIdToken(),...(body?{'Content-Type':'application/json'}:{})},...(body?{body:JSON.stringify(body)}:{})});}catch{throw Error('Network or server error — please try again. / 网络或服务器错误，请重试。');}
    const result=await response.json().catch(()=>({}));
    if(response.ok)return result;
    if(response.status===409){await load(true);status('This row was changed by someone else — showing the latest data.',true);throw Object.assign(Error('conflict'),{handled:true});}
    if(response.status===403)throw Error('You do not have permission to change contacts.');
    if(response.status===401)throw Error('Please sign in again.');
    throw Error(result.error||'Could not save the change.');
  }
  const record=(kind,id)=>(kind==='code'?data.codes:data.contacts).find(r=>r.id===id);
  const findCell=(kind,id,field)=>document.querySelector(`td[data-kind="${kind}"][data-id="${id}"][data-field="${field}"]`);
  function flash(kind,id,field){const td=findCell(kind,id,field);if(td){td.classList.add('is-saved');setTimeout(()=>td.classList.remove('is-saved'),1600);}}

  function edit(td){
    if(td.querySelector('input'))return;
    const kind=td.dataset.kind,id=Number(td.dataset.id),field=td.dataset.field,row=record(kind,id);if(!row)return;
    const original=String(row[field]??'');
    const input=document.createElement('input');input.className='contact-edit-input';input.value=original;input.maxLength=200;input.setAttribute('aria-label','Edit '+(td.dataset.label||field));
    if(/email/i.test(field))input.type='email';if(field==='phone')input.type='tel';
    td.replaceChildren(input);input.focus();input.select();
    let done=false;
    const finish=async save=>{
      if(done)return;done=true;
      const value=input.value.trim();
      if(!save||value===original){render();return;}
      td.classList.add('is-saving');input.disabled=true;status('Saving…');
      try{data=await request('POST',`/${kind}/${id}`,{field,value,revision:row.revision});status('');render();flash(kind,id,field);}
      catch(error){if(!error.handled){status(error.message,true);render();}}
    };
    input.addEventListener('keydown',event=>{if(event.key==='Enter'){event.preventDefault();finish(true);}if(event.key==='Escape'){event.preventDefault();event.stopPropagation();finish(false);}});
    input.addEventListener('blur',()=>finish(true));
  }
  async function add(kind,group){
    if(!user||!data)return;status('Adding row…');
    try{
      const before=new Set((kind==='code'?data.codes:data.contacts).map(r=>r.id));
      data=await request('POST','/'+kind,kind==='contact'?{group,fields:{}}:{fields:{}});
      if(query())$('contact-search').value='';
      status('');render();
      const added=(kind==='code'?data.codes:data.contacts).find(r=>!before.has(r.id));
      const td=added&&findCell(kind,added.id,'name');
      if(td){td.scrollIntoView({block:'center'});edit(td);}
    }catch(error){if(!error.handled)status(error.message,true);}
  }
  async function remove(kind,id){
    const row=record(kind,id);if(!row)return;
    const label=kind==='contact'?(row.name||'this empty contact'):([row.code,row.name].filter(Boolean).join(' · ')||'this empty code');
    if(!confirm(`Delete ${label}? This cannot be undone.`))return;
    status('Deleting…');
    try{data=await request('POST',`/${kind}/${id}/delete`,{revision:row.revision});status('');render();}
    catch(error){if(!error.handled)status(error.message,true);}
  }
  // ---- drag and drop (pointer events: works with mouse and touch) ----
  async function moveTo(id,group,beforeId){
    const row=record('contact',id);if(!row)return;
    const same=data.contacts.filter(c=>c.group===group&&c.id!==id),index=beforeId==null?same.length:same.findIndex(c=>c.id===beforeId);
    const now=data.contacts.filter(c=>c.group===group);
    if(row.group===group&&now.indexOf(row)===index)return; // dropped where it already was
    // optimistic: show the new order at once, roll back if the save fails
    const previous=data;
    data={...data,contacts:data.contacts.filter(c=>c.id!==id)};
    const moved={...row,group},at=beforeId==null?-1:data.contacts.findIndex(c=>c.id===beforeId);
    if(at<0){const last=data.contacts.map(c=>c.group).lastIndexOf(group);data.contacts.splice(last<0?data.contacts.length:last+1,0,moved);}else data.contacts.splice(at,0,moved);
    render();status('Saving…');
    try{data=await request('POST',`/contact/${id}/move`,{group,beforeId,revision:row.revision});status('');render();flash('contact',id,'name');}
    catch(error){if(!error.handled){data=previous;render();status(error.message,true);}}
  }
  let drag=null;
  function dropTarget(x,y){
    const el=document.elementFromPoint(x,y),tr=el?.closest('#contact-groups tbody tr[data-group]');if(!tr)return null;
    if(tr.classList.contains('contact-group-row')){const first=data.contacts.find(c=>c.group===tr.dataset.group&&c.id!==drag.id);return {tr,where:'after',group:tr.dataset.group,beforeId:first?first.id:null};}
    const id=Number(tr.dataset.contactId),rect=tr.getBoundingClientRect(),upper=y<rect.top+rect.height/2;
    if(upper)return {tr,where:'before',group:tr.dataset.group,beforeId:id===drag.id?drag.nextId:id};
    const rows=data.contacts.filter(c=>c.group===tr.dataset.group&&c.id!==drag.id),i=rows.findIndex(c=>c.id===id);
    return {tr,where:'after',group:tr.dataset.group,beforeId:id===drag.id?drag.nextId:(rows[i+1]?.id??null)};
  }
  function clearMarks(){document.querySelectorAll('#contact-groups .drop-before,#contact-groups .drop-after').forEach(el=>el.classList.remove('drop-before','drop-after'));}
  $('contact-groups').addEventListener('pointerdown',event=>{
    const handle=event.target.closest('.contact-drag');if(!handle||!data||event.button>0)return;
    event.preventDefault();handle.setPointerCapture(event.pointerId);
    const id=Number(handle.dataset.id),row=record('contact',id),rows=data.contacts.filter(c=>c.group===row.group),i=rows.findIndex(c=>c.id===id);
    drag={id,handle,tr:handle.closest('tr'),nextId:rows[i+1]?.id??null,target:null};drag.tr.classList.add('is-dragging');document.body.classList.add('contact-dragging');
  });
  $('contact-groups').addEventListener('pointermove',event=>{
    if(!drag)return;
    clearMarks();drag.target=dropTarget(event.clientX,event.clientY);
    if(drag.target)drag.target.tr.classList.add(drag.target.where==='before'?'drop-before':'drop-after');
    if(event.clientY<60)scrollBy(0,-12);else if(event.clientY>innerHeight-60)scrollBy(0,12);
  });
  const endDrag=commit=>{
    if(!drag)return;const {id,target,tr}=drag;drag=null;clearMarks();tr.classList.remove('is-dragging');document.body.classList.remove('contact-dragging');
    if(commit&&target)moveTo(id,target.group,target.beforeId);
  };
  $('contact-groups').addEventListener('pointerup',()=>endDrag(true));
  $('contact-groups').addEventListener('pointercancel',()=>endDrag(false));
  // ---- dragging whole groups ----
  let groupDrag=null;
  const groupOrder=()=>(data.groupList||[]).filter(g=>g.id);
  async function moveGroupTo(id,beforeId){
    const g=groupOrder().find(x=>x.id===id);if(!g)return;
    const others=data.groupList.filter(x=>x.id!==id),at=beforeId==null?others.length:others.findIndex(x=>x.id===beforeId);
    if(at<0)return;
    const next=[...others];next.splice(at,0,g);
    if(next.every((x,i)=>x===data.groupList[i]))return; // dropped where it already was
    const previous=data;data={...data,groupList:next,groups:next.map(x=>x.name)};render();status('Saving…');
    try{data=await request('POST',`/group/${id}/move`,{beforeId,revision:g.revision});status('');render();}
    catch(error){if(!error.handled){data=previous;render();status(error.message,true);}}
  }
  function groupDropTarget(x,y){
    const tr=document.elementFromPoint(x,y)?.closest('#contact-groups tbody tr[data-group]');if(!tr)return null;
    const name=tr.dataset.group;if(name===groupDrag.name)return null;
    const order=groupOrder().filter(g=>g.id!==groupDrag.id),i=order.findIndex(g=>g.name===name);if(i<0)return null;
    const rows=[...document.querySelectorAll('#contact-groups tbody tr[data-group]')].filter(r=>r.dataset.group===name);
    if(tr.classList.contains('contact-group-row')&&y<tr.getBoundingClientRect().top+tr.getBoundingClientRect().height/2)return {tr,where:'before',beforeId:order[i].id};
    return {tr:rows.at(-1),where:'after',beforeId:order[i+1]?.id??null};
  }
  $('contact-groups').addEventListener('pointerdown',event=>{
    const handle=event.target.closest('.contact-group-drag');if(!handle||!data||event.button>0)return;
    event.preventDefault();handle.setPointerCapture(event.pointerId);
    const id=Number(handle.dataset.groupId),g=groupOrder().find(x=>x.id===id);if(!g)return;
    const rows=[...document.querySelectorAll('#contact-groups tbody tr[data-group]')].filter(r=>r.dataset.group===g.name);
    groupDrag={id,name:g.name,rows,target:null};rows.forEach(r=>r.classList.add('is-dragging'));document.body.classList.add('contact-dragging');
  });
  $('contact-groups').addEventListener('pointermove',event=>{
    if(!groupDrag)return;
    clearMarks();groupDrag.target=groupDropTarget(event.clientX,event.clientY);
    if(groupDrag.target)groupDrag.target.tr.classList.add(groupDrag.target.where==='before'?'drop-before':'drop-after');
    if(event.clientY<60)scrollBy(0,-12);else if(event.clientY>innerHeight-60)scrollBy(0,12);
  });
  const endGroupDrag=commit=>{
    if(!groupDrag)return;const {id,target,rows}=groupDrag;groupDrag=null;clearMarks();rows.forEach(r=>r.classList.remove('is-dragging'));document.body.classList.remove('contact-dragging');
    if(commit&&target)moveGroupTo(id,target.beforeId);
  };
  $('contact-groups').addEventListener('pointerup',()=>endGroupDrag(true));
  $('contact-groups').addEventListener('pointercancel',()=>endGroupDrag(false));
  $('contact-groups').addEventListener('keydown',event=>{
    const handle=event.target.closest('.contact-group-drag');if(!handle||!data||!['ArrowUp','ArrowDown'].includes(event.key))return;
    event.preventDefault();
    const id=Number(handle.dataset.groupId),order=groupOrder(),i=order.findIndex(g=>g.id===id);if(i<0)return;
    const done=()=>document.querySelector(`.contact-group-drag[data-group-id="${id}"]`)?.focus();
    if(event.key==='ArrowUp'&&i>0)moveGroupTo(id,order[i-1].id).then(done);
    if(event.key==='ArrowDown'&&i<order.length-1)moveGroupTo(id,order[i+2]?.id??null).then(done);
  });
  $('contact-groups').addEventListener('keydown',event=>{
    const handle=event.target.closest('.contact-drag');if(!handle||!data||!['ArrowUp','ArrowDown'].includes(event.key))return;
    event.preventDefault();
    const id=Number(handle.dataset.id),row=record('contact',id),groups=(data.groupList||[]).map(g=>g.name),gi=groups.indexOf(row.group);
    const rows=data.contacts.filter(c=>c.group===row.group),i=rows.findIndex(c=>c.id===id);
    const moveContact=(...args)=>moveTo(...args).then(()=>document.querySelector(`.contact-drag[data-id="${id}"]`)?.focus());
    if(event.key==='ArrowUp'){
      if(i>0)moveContact(id,row.group,rows[i-1].id);
      else if(gi>0)moveContact(id,groups[gi-1],null);
    }else{
      if(i<rows.length-1)moveContact(id,row.group,rows[i+2]?.id??null);
      else if(gi>=0&&gi<groups.length-1){const first=data.contacts.find(c=>c.group===groups[gi+1]);moveContact(id,groups[gi+1],first?first.id:null);}
    }
  });
  // ---- groups ----
  const groupById=id=>(data.groupList||[]).find(g=>g.id===id);
  function inlineInput(host,value,label,onSave){
    const input=document.createElement('input');input.className='contact-edit-input contact-group-input';input.value=value;input.maxLength=40;input.setAttribute('aria-label',label);
    host.replaceChildren(input);input.focus();input.select();
    let done=false;const finish=save=>{if(done)return;done=true;const v=input.value.trim();if(!save||!v||v===value){render();return;}input.disabled=true;onSave(v);};
    input.addEventListener('keydown',event=>{if(event.key==='Enter'){event.preventDefault();finish(true);}if(event.key==='Escape'){event.preventDefault();event.stopPropagation();finish(false);}});
    input.addEventListener('blur',()=>finish(true));
  }
  async function groupAction(path,body,saving){
    status(saving);
    try{data=await request('POST','/group'+path,body);status('');render();}
    catch(error){if(!error.handled){status(error.message,true);render();}}
  }
  function renameGroup(title){
    const g=groupById(Number(title.dataset.groupId));if(!g)return;
    inlineInput(title,g.name,'Rename group',name=>groupAction('/'+g.id,{name,revision:g.revision},'Saving…'));
  }
  function deleteGroup(id){
    const g=groupById(id);if(!g)return;
    const count=data.contacts.filter(c=>c.group===g.name).length;
    if(count){status(`${g.name} still has ${count} contact${count===1?'':'s'}. Delete or move them before deleting the group. / 组内还有 ${count} 人，请先删除或移走。`,true);return;}
    if(!confirm(`Delete the group ${g.name}?`))return;
    groupAction('/'+g.id+'/delete',{revision:g.revision},'Deleting…');
  }
  function addGroup(button){
    inlineInput(button.parentElement,'','New group name',name=>groupAction('',{name},'Adding group…'));
    button.parentElement.querySelector('input').placeholder='New group name';
  }
  $('contact-groups').addEventListener('dblclick',event=>{const title=event.target.closest('.contact-group-title[data-group-id]');if(title&&user&&data){event.preventDefault();window.getSelection()?.removeAllRanges();renameGroup(title);}});
  $('contact-groups').addEventListener('click',event=>{
    const del=event.target.closest('.contact-group-delete');if(del){deleteGroup(Number(del.dataset.groupId));return;}
    const add=event.target.closest('#add-group');if(add&&user&&data)addGroup(add);
  });
  for(const host of [$('contact-groups'),$('ids-body')]){
    // Single click keeps links working (call / email); double click edits.
    host.addEventListener('dblclick',event=>{const avatar=event.target.closest('.contact-avatar[data-contact]');if(avatar&&user&&data){event.preventDefault();avatarClicked(avatar,true);return;}const td=event.target.closest('td.contact-editable');if(td&&user&&data){event.preventDefault();window.getSelection()?.removeAllRanges();edit(td);}});
    host.addEventListener('click',event=>{
      const avatar=event.target.closest('.contact-avatar[data-contact]');if(avatar&&user&&data){if(event.detail<2)avatarClicked(avatar,false);return;}
      const removeButton=event.target.closest('.contact-delete');if(removeButton){remove(removeButton.dataset.kind,Number(removeButton.dataset.id));return;}
      const addButton=event.target.closest('.contact-add-inline');if(addButton)add('contact',addButton.dataset.group);
    });
  }
  $('add-code').onclick=()=>add('code');

  async function load(refresh=false){
    if(!user||busy)return;busy=true;$('contact-refresh').disabled=true;if(!refresh)status('Loading contacts…');
    try{
      const response=await fetch(base(),{cache:'no-store',headers:{...(window.workspaceHeaders?.()||{}),Authorization:'Bearer '+await user.getIdToken()}});
      const result=await response.json().catch(()=>({}));
      if(response.status===403){data=null;$('contact-groups').replaceChildren();$('ids-body').replaceChildren();document.querySelector('.hr-organization')?.classList.add('contact-no-access');throw Error('You do not have permission to view Contact. Only Lake and Supervisors can open this page. / 只有 Lake 和 Supervisor 可以查看此页面。');}
      if(!response.ok)throw Error(result.error||'Contacts are unavailable.');
      data=result;if(!refresh)status('');render();
    }catch(error){status(error instanceof TypeError?'Network or server error — please try again. / 网络或服务器错误，请重试。':error.message,true);}
    finally{busy=false;$('contact-refresh').disabled=false;}
  }
  $('contact-refresh').onclick=()=>{status('');load(true);};

  function start(){
    if(!window.firebase?.apps?.length){$('contact-status').innerHTML='Sign in to view contacts. <a href="/login.html">Sign in →</a>';return;}
    const accountScript=document.createElement('script');accountScript.src='/flight-account.js?v=20261101-hr-account';document.head.append(accountScript);
    firebase.auth().onAuthStateChanged(current=>{user=current;data=null;$('contact-groups').replaceChildren();$('ids-body').replaceChildren();if(!user){$('contact-status').innerHTML='Sign in to view contacts. <a href="/login.html">Sign in →</a>';return;}load();});
  }
  if(document.readyState==='complete')start();else window.addEventListener('load',start,{once:true});
})();
