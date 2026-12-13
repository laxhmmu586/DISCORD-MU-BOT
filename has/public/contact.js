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

  function renderContacts(q){
    const host=$('contact-groups');host.replaceChildren();
    const rows=data.contacts.filter(c=>matches(q,c.name,c.phone,c.personalEmail,c.workEmail,c.group,...c.employees.map(e=>e.employeeId)));
    const groups=new Map();for(const c of rows){if(!groups.has(c.group))groups.set(c.group,[]);groups.get(c.group).push(c);}
    for(const [group,list] of groups){
      const section=document.createElement('section');section.className='contact-group';
      section.innerHTML=`<h3>${escape(group)} <span>${list.length}</span></h3><div class="contact-grid">${list.map(c=>`<article class="contact-card"><div class="contact-avatar" aria-hidden="true">${escape((c.name.match(/[A-Za-z]/)||['·'])[0].toUpperCase())}</div><div class="contact-body"><strong>${escape(c.name)}</strong>${c.employees.length?`<span class="contact-ids">${c.employees.map(e=>`<em title="Level ${escape(e.level)} · ${escape(e.workGroup)}">Code ${escape(e.employeeId)}</em>`).join('')}</span>`:''}${c.phone?`<a href="${escape(telHref(c.phone))}">☎ ${escape(c.phone)}</a>`:''}${c.workEmail?`<a href="mailto:${escape(c.workEmail)}">✉ ${escape(c.workEmail)}</a>`:''}${c.personalEmail?`<a href="mailto:${escape(c.personalEmail)}">✉ ${escape(c.personalEmail)}</a>`:''}${!c.phone&&!c.workEmail&&!c.personalEmail?'<small>No contact details yet</small>':''}</div></article>`).join('')}</div>`;
      host.append(section);
    }
    if(!rows.length)host.innerHTML='<p class="hr-state">No contacts match your search.</p>';
  }
  function renderIds(q){
    const rows=data.employees.filter(e=>matches(q,e.name,e.employeeId,e.level,e.workGroup,e.department));
    $('ids-body').innerHTML=rows.length?rows.map(e=>`<tr><td data-label="Name">${e.name?escape(e.name):'<span class="contact-muted">—</span>'}</td><td data-label="Code"><strong>${escape(e.employeeId)}</strong></td><td data-label="Password">${e.password?`<span class="contact-pw"><code class="contact-pw-text">${escape(e.password)}</code><button type="button" class="contact-pw-copy" data-copy="${data.employees.indexOf(e)}" aria-label="Copy password">Copy</button></span>`:'<span class="contact-muted">—</span>'}</td><td data-label="Level">${escape(e.level)}</td><td data-label="Work group">${escape(e.workGroup)}</td><td data-label="Department">${escape(e.department)}</td><td data-label="PBB log"><span class="contact-pbb ${e.pbbLog?'is-yes':'is-no'}" aria-label="${e.pbbLog?'Yes':'No'}">${e.pbbLog?'✓':'✕'}</span></td></tr>`).join(''):'<tr><td colspan="7" class="contact-muted">No codes match your search.</td></tr>';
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

  async function load(refresh=false){
    if(!user||busy)return;busy=true;$('contact-refresh').disabled=true;status(refresh?'Refreshing…':'Loading contacts…');
    try{
      const response=await fetch(base()+'/employee-admin-api/contacts'+(refresh?'?refresh=1':''),{cache:'no-store',headers:{...(window.workspaceHeaders?.()||{}),Authorization:'Bearer '+await user.getIdToken()}});
      const result=await response.json().catch(()=>({}));
      if(response.status===403)throw Error('You do not have permission to view contacts.');
      if(!response.ok)throw Error(result.error||'Contacts are unavailable.');
      data=result;status('');render();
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
