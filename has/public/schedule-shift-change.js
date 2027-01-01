// Shift Change: Give Away (a resting colleague takes the shift) and Swap Shifts (two days change places).
// An employee sends a request: the colleague accepts, then a manager approves. A manager confirms at once.
(()=>{
 const el=(tag,cls,text)=>{const n=document.createElement(tag);if(cls)n.className=cls;if(text!==undefined)n.textContent=text;return n;};
 const working=a=>Boolean(a&&!['X','VAC','N','CS','CO'].includes(a.code));
 const today=()=>new Intl.DateTimeFormat('en-CA',{timeZone:'America/Los_Angeles',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const part=(date,options)=>new Date(date+'T12:00:00Z').toLocaleDateString('en-US',{...options,timeZone:'UTC'});
 const day=date=>part(date,{month:'short',day:'numeric'}),weekday=date=>part(date,{weekday:'short'});
 const icon=path=>{const n=document.createElementNS('http://www.w3.org/2000/svg','svg');n.setAttribute('viewBox','0 0 24 24');n.setAttribute('aria-hidden','true');n.innerHTML='<path fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" d="'+path+'"/>';return n;};
 const calendar='M7 5h10a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H7a3 3 0 0 1-3-3V8a3 3 0 0 1 3-3ZM8 3v4m8-4v4M4 11h16',chevron='m6 9 6 6 6-6';
 function face(person){const n=el('span','sc-face',(person?.name||'?').slice(0,2).toUpperCase());n.setAttribute('aria-hidden','true');if(person?.avatar){const img=el('img');img.src=person.avatar;img.alt='';img.onerror=()=>img.remove();n.append(img);}return n;}
 function duty(a,old=false){if(!a)return el('span','sc-duty sc-none','—');const n=el('span','sc-duty'+(old?' sc-off':''),a.displayLabel||a.code);if(/^#[0-9a-f]{6}$/i.test(a.color||''))n.style.backgroundColor=a.color;return n;}
 // cells: {date: {own, partner}}. One row for each shift that gets a new person.
 function rows(cells,owner,partner){
  const host=el('div','sc-result'),columns=el('div','sc-columns');columns.append(el('i'),el('b',undefined,'BEFORE'),el('i'),el('b',undefined,'AFTER'));host.append(columns);
  const who=(person,a,old)=>{const n=el('span','sc-who');n.append(face(person),el('span',undefined,person.name),duty(a,old));return n;};
  for(const date of Object.keys(cells).sort()){let first=true;for(const [from,to,a] of [[owner,partner,cells[date].own],[partner,owner,cells[date].partner]].filter(row=>working(row[2]))){const row=el('div','sc-row'+(first?'':' sc-same-day')),stamp=el('span',first?'sc-date':'');if(first)stamp.append(day(date),el('small',undefined,weekday(date)));row.append(stamp,who(from,a,true),el('span','sc-arrow','→'),who(to,a));host.append(row);first=false;}}
  return host;
 }
 window.ShiftChange={rows};
 const button=el('button');button.type='button';button.id='quick-shift-change';button.innerHTML='<img src="/assets/shift-change-v1.png" alt=""><span>Shift Change</span>';document.querySelector('.quick-access-actions').append(button);
 const panel=el('dialog','shift-change');panel.id='shift-change';panel.setAttribute('aria-labelledby','shift-change-title');
 panel.innerHTML='<form><div class="sc-head"><h2 id="shift-change-title">Shift Change</h2><button type="button" class="sc-close" aria-label="Close Shift Change">×</button></div><div class="sc-modes"><button type="button" data-mode="give">Give Away</button><button type="button" data-mode="swap">Swap Shifts</button></div><section class="sc-card"><h3>Your shift</h3><div class="sc-fields" data-own></div></section><section class="sc-card"><h3 data-title></h3><div class="sc-fields" data-partner></div></section><div data-result></div><div class="sc-foot"><p class="sc-note"></p><p class="sc-error" role="alert"></p><p class="sc-flow"></p><button type="submit" class="sc-send"></button><button type="button" class="sc-cancel">Cancel</button></div></form>';document.body.append(panel);
 const $=selector=>panel.querySelector(selector),menu=el('div','sc-menu');menu.hidden=true;menu.setAttribute('role','listbox');panel.append(menu);
 let state=null,schedule=null,form=null,run=0,busy=false,anchor=null;
 const self=()=>state.canEdit?'':'view=self',api=(path,body)=>peopleApi('/staff-schedule-api'+path,body);
 const person=id=>{const p=schedule?.employees.find(p=>p.id===id);return p?{id:p.id,name:p.nickname||p.name,avatar:p.avatar}:null;};
 const shift=(id,date)=>schedule?.days.find(d=>d.date===date)?.assignments[id]||null;
 const workDays=id=>(schedule?.days||[]).filter(d=>d.date>=today()&&working(d.assignments[id])).map(d=>d.date);
 const closeMenu=()=>{menu.hidden=true;anchor?.setAttribute('aria-expanded','false');anchor=null;};
 function pick(label,content,items){
  const b=el('button','sc-pick');b.type='button';b.append(...content);b.setAttribute('aria-label',label);
  if(!items){b.disabled=true;return b;}
  b.append(icon(chevron));b.setAttribute('aria-haspopup','listbox');b.setAttribute('aria-expanded','false');b.disabled=busy;
  b.onclick=()=>{
   if(anchor===b){closeMenu();return;}closeMenu();menu.replaceChildren();menu.setAttribute('aria-label',label);
   for(const item of items){const option=el('button','sc-option');option.type='button';option.setAttribute('role','option');option.setAttribute('aria-selected',String(Boolean(item.selected)));option.disabled=Boolean(item.reason);const text=el('span');text.append(item.text);if(item.reason)text.append(el('small',undefined,item.reason));option.append(...(item.person?[face(item.person)]:[]),text,...(item.shift!==undefined?[duty(item.shift)]:[]));option.onclick=()=>{closeMenu();item.choose();};menu.append(option);}
   if(!items.length)menu.append(el('p',undefined,'Nothing to choose.'));
   anchor=b;b.setAttribute('aria-expanded','true');menu.hidden=false;const at=b.getBoundingClientRect(),box=panel.getBoundingClientRect(),below=box.bottom-at.bottom-18,above=at.top-box.top-18,up=below<220&&above>below;
   menu.style.width=Math.max(at.width,250)+'px';menu.style.maxHeight=Math.min(380,up?above:below)+'px';menu.style.left=Math.max(10,Math.min(at.left-box.left,box.width-Math.max(at.width,250)-10))+'px';menu.style.top=up?'auto':at.bottom-box.top+6+'px';menu.style.bottom=up?box.bottom-at.top+6+'px':'auto';
   (menu.querySelector('[aria-selected=true]')||menu.querySelector('button:not(:disabled)'))?.focus();
  };return b;
 }
 const text=(value,empty)=>el('span',value?undefined:'sc-empty',value||empty),dateText=date=>day(date)+', '+weekday(date);
 const partnerPick=()=>form.options?.employees.find(p=>p.id===form.partnerId),backDay=()=>form.options?.days?.find(d=>d.date===form.returnDate);
 function draw(){
  closeMenu();const manager=state.canEdit,own=person(form.employeeId),partner=person(form.partnerId),swap=form.mode==='swap',mine=shift(form.employeeId,form.date);
  for(const b of panel.querySelectorAll('[data-mode]')){b.setAttribute('aria-pressed',String(b.dataset.mode===form.mode));b.disabled=busy;}
  $('[data-own]').replaceChildren(
   pick('Date of your shift',[icon(calendar),text(form.date&&dateText(form.date),'No shift')],workDays(form.employeeId).map(date=>({text:dateText(date),shift:shift(form.employeeId,date),selected:date===form.date,choose:()=>choose({date})}))),
   pick('Employee'+(own?': '+own.name:''),[face(own),text(own?.name,'Choose')],manager?schedule.employees.map(p=>person(p.id)).map(p=>({text:p.name,person:p,shift:shift(p.id,form.date),selected:p.id===form.employeeId,reason:workDays(p.id).length?'':'No shifts',choose:()=>choose({employeeId:p.id})})):null),duty(mine));
  $('[data-title]').textContent=swap?'Swap with':'Give to';
  const people=pick('Colleague'+(partner?': '+partner.name:''),[...(partner?[face(partner)]:[]),text(partner?.name,form.date&&!form.options?'Loading…':'Choose a colleague')],[...(form.options?.employees||[])].sort((a,b)=>b.eligible-a.eligible).map(p=>({text:p.name,person:person(p.id)||p,shift:p.assignment,reason:p.reason,selected:p.id===form.partnerId,choose:()=>choose({partnerId:p.id})}))),fields=$('[data-partner]');
  fields.classList.toggle('sc-one',!swap);
  if(swap){const back=backDay(),dates=pick('Date of the colleague’s shift',[icon(calendar),text(form.returnDate&&dateText(form.returnDate),partner&&!form.options?.days?'Loading…':'Choose')],(form.options?.days||[]).map(d=>({text:dateText(d.date),shift:d.assignment,reason:d.reason,selected:d.date===form.returnDate,choose:()=>choose({returnDate:d.date})})));if(!partner)dates.disabled=true;fields.replaceChildren(people,dates,duty(back?.assignment));}
  else fields.replaceChildren(people);
  const chosen=swap?backDay():partnerPick(),ready=Boolean(mine&&partner&&chosen),host=$('[data-result]');host.replaceChildren();
  if(ready){const cells={[form.date]:{own:mine,partner:shift(partner.id,form.date)}};if(swap)cells[form.returnDate]={own:shift(own.id,form.returnDate),partner:chosen.assignment};const result=rows(cells,own,partner);result.classList.add('sc-card');host.append(result);}
  $('.sc-note').textContent=ready?(chosen.warnings||[]).join(' '):'';$('.sc-error').textContent=form.error||'';
  const flow=$('.sc-flow');flow.hidden=manager||!ready;if(ready)flow.replaceChildren(el('b',undefined,partner.name+' accepts'),' → ',el('b',undefined,'Manager approves'),el('span',undefined,' → Schedule updates'));
  const send=$('.sc-send');send.textContent=busy?(manager?'Saving…':'Sending…'):manager?'Confirm':'Send Request';send.disabled=busy||!ready;
 }
 // Each choice clears what depended on it, and asks the server who and which days are possible.
 async function choose(change){
  if(change.employeeId&&change.employeeId!==form.employeeId){const days=workDays(change.employeeId);if(!days.includes(form.date))change.date=days[0]||'';if(change.employeeId===form.partnerId)change.partnerId='';}
  Object.assign(form,change,{error:''});if(!('returnDate' in change)){form.options=null;if(change.partnerId!==undefined||change.mode||change.employeeId)form.returnDate='';}
  form.requestId=crypto.randomUUID();draw();if('returnDate' in change||!form.date)return;
  const version=++run;try{
   const options=await api('/requests/shift-options?'+new URLSearchParams({mode:form.mode,employeeId:form.employeeId,date:form.date,...(form.mode==='swap'&&form.partnerId?{partnerId:form.partnerId}:{}),...(state.canEdit?{}:{view:'self'})}));if(version!==run)return;
   form.options=options;if(!partnerPick()?.eligible){form.partnerId='';form.returnDate='';}if(!backDay()?.eligible)form.returnDate='';
  }catch(error){if(version!==run)return;form.options={employees:[]};form.error=error.message;}draw();
 }
 async function open(){
  if(!state?.employeeId)return;busy=false;const version=++run;form={mode:'swap',employeeId:state.employeeId,date:'',partnerId:'',returnDate:'',options:null,error:'',requestId:''};schedule=state;draw();panel.showModal();
  // The page may show a past month: the form always works on the current schedule.
  try{const fresh=await api('?schema=2'+(self()?'&'+self():''));if(version!==run||!state)return;schedule=fresh;const days=workDays(form.employeeId);await choose({date:days[0]||''});if(!days.length&&!state.canEdit){form.error='You have no working shift to change.';draw();}}
  catch(error){if(version!==run)return;form.error=error.message;draw();}
 }
 const close=()=>{if(!busy)panel.close();};
 button.onclick=()=>void open();$('.sc-close').onclick=close;$('.sc-cancel').onclick=close;
 for(const b of panel.querySelectorAll('[data-mode]'))b.onclick=()=>{if(b.dataset.mode!==form.mode)void choose({mode:b.dataset.mode});};
 panel.addEventListener('cancel',event=>{if(!menu.hidden){event.preventDefault();const back=anchor;closeMenu();back?.focus();}else if(busy)event.preventDefault();});
 panel.addEventListener('close',()=>{run++;closeMenu();});
 panel.addEventListener('pointerdown',event=>{if(!menu.hidden&&!menu.contains(event.target)&&!anchor?.contains(event.target))closeMenu();});$('form').addEventListener('scroll',closeMenu);
 menu.onkeydown=event=>{if(!['ArrowDown','ArrowUp'].includes(event.key))return;event.preventDefault();const list=[...menu.querySelectorAll('button:not(:disabled)')];if(list.length)list[(list.indexOf(document.activeElement)+(event.key==='ArrowDown'?1:-1)+list.length)%list.length].focus();};
 $('form').onsubmit=async event=>{
  event.preventDefault();if(busy||$('.sc-send').disabled)return;const manager=state.canEdit,sent=form;busy=true;form.error='';draw();
  try{
   const result=await api('/requests',{requestId:form.requestId,type:'shift_change',mode:form.mode,date:form.date,partnerId:form.partnerId,...(form.mode==='swap'?{returnDate:form.returnDate}:{}),...(manager?{confirm:true,employeeId:form.employeeId}:{})});
   busy=false;if(form!==sent)return;panel.close();window.dispatchEvent(new Event('schedule-timesheet-submitted'));
   if(manager)window.dispatchEvent(new Event('schedule-reload'));else window.dispatchEvent(new CustomEvent('schedule-request-open',{detail:{id:result.id}}));
  }catch(error){busy=false;if(form!==sent)return;if([400,409].includes(error.status))form.requestId=crypto.randomUUID();form.error=error.message;draw();}
 };
 window.addEventListener('schedule-state',event=>{const next=event.detail;if(panel.open&&(next?.employeeId!==state?.employeeId||next?.canEdit!==state?.canEdit)){busy=false;panel.close();}state=next;});
})();
