(() => {
 const model=window.ChargeFormModel,button=document.getElementById('briefing-charge-form');if(!model||!button)return;
 const esc=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const host=button.closest('.flight-forms')?.querySelector('[data-charge-form-host]');
 const dialog=document.createElement(host?'section':'dialog');dialog.className=host?'charge-embedded':'charge-dialog';dialog.setAttribute('aria-labelledby','charge-dialog-title');
 const isOpen=()=>host?Boolean(state):dialog.open;
 dialog.innerHTML='<header class="charge-controls"><h2 id="charge-dialog-title">Charge Form</h2><label>Paper <select id="charge-paper-size"><option value="A4">A4</option><option value="Letter">Letter</option></select></label><button type="button" data-layout-toggle aria-expanded="false">Edit layout</button><button type="button" data-price-toggle hidden>Edit prices</button><button type="button" data-charge-print disabled>Print</button><button type="button" data-charge-close aria-label="Close Charge Form">×</button></header><p class="charge-feedback" data-charge-pricing role="status"></p><p class="charge-feedback" role="status" aria-live="polite"></p><form class="charge-price-editor" hidden><h3>Shared prices</h3><p>CNY items are converted using the form’s exchange rate. Upgrade prices are fixed USD.</p><div></div><button type="submit">Save prices</button><button type="button" data-price-cancel>Cancel</button></form><div class="charge-layout-editor" hidden></div><div class="charge-preview"></div>';
 const closeButton=dialog.querySelector('[data-charge-close]');
 if(host){
  closeButton.hidden=true;
  dialog.querySelector('#charge-dialog-title').hidden=true;
 }
 (host||document.body).append(dialog);const preview=dialog.querySelector('.charge-preview'),status=dialog.querySelector('.charge-feedback:not([data-charge-pricing])'),editor=dialog.querySelector('.charge-price-editor'),print=dialog.querySelector('[data-charge-print]'),toggle=dialog.querySelector('[data-price-toggle]');
 let state=null,loading=false,saving=false,generation=0,ready=false,cachedState=null,defaultsPending=null,ratePending=null,rateDirty=false,rateSaving=false,editorRevision=0,editorDirty=false,refreshing=false;
 const today=()=>{const parts=new Intl.DateTimeFormat('en-US',{timeZone:'America/Los_Angeles',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());return ['year','month','day'].map(type=>parts.find(p=>p.type===type).value).join('-');};
 const check=(label,key)=>'<input type="checkbox" aria-label="'+esc(label)+'" data-charge-check="'+esc(key)+'">';
 const input=(label,attrs='')=>'<input aria-label="'+esc(label)+'" '+attrs+'>';
 function table(title,rows,special=false,header=true){return '<table class="charge-table'+(rows===model.groups.business||rows===model.groups.first?' charge-upgrade-table':'')+'"><caption>'+esc(title)+'</caption><colgroup><col class="charge-check-col"><col><col class="charge-amount-col">'+(special?'<col class="charge-amount-col">':'')+'<col class="charge-rmk-col"></colgroup>'+(header?'<thead><tr><th></th><th>Item</th>'+(special?'<th>CNY</th>':'')+'<th>USD</th><th>RMK</th></tr></thead>':'')+'<tbody>'+rows.map(item=>'<tr><td>'+check(title+' · '+item.label,item.id)+'</td><td>'+esc(item.label)+'</td>'+(special?'<td data-charge-base="'+item.id+'"></td>':'')+'<td data-charge-usd="'+item.id+'"></td><td>'+input(title+' · '+item.label+' RMK','class="charge-rmk" maxlength="60"')+'</td></tr>').join('')+'</tbody></table>';}
 function baggageTable(){
  const international=new Map(model.groups.international.map(item=>[item.label,item]));
  const price=(item,route)=>item?'<label class="charge-baggage-choice">'+check(route+' · '+item.label,item.id)+'<span data-charge-usd="'+item.id+'"></span></label>':'<span aria-label="Unavailable">—</span>';
  return '<table class="charge-table charge-baggage"><caption>Excess baggage</caption><thead><tr><th scope="col">Item</th><th scope="col">Domestic</th><th scope="col">International</th><th scope="col">RMK</th></tr></thead><tbody>'+model.groups.china.map(item=>'<tr><th scope="row">'+esc(item.label)+'</th><td>'+price(item,'Domestic')+'</td><td>'+price(international.get(item.label),'International')+'</td><td>'+input(item.label+' RMK','class="charge-rmk" maxlength="60"')+'</td></tr>').join('')+'</tbody></table>';
 }
 function sheet(){return '<article class="charge-paper"><header class="charge-brand"><img src="/has/assets/charge-form/china-eastern-logo.png" alt="中国东方航空 CHINA EASTERN"><div><h1>付费项目旅客告知书</h1><h2>Passenger Notice for Paid Services</h2></div></header><section class="charge-passenger"><label>Passenger Name: '+input('Passenger Name','maxlength="100"')+'</label><label>BN: '+input('BN','maxlength="20"')+'</label><label>Flight No.: '+input('Flight No.','maxlength="10"')+'</label><label>Flight Date: '+input('Flight Date','type="date"')+'</label><label class="charge-rate">Today Exchange Rate <small>USD / CNY</small>'+input('Exchange rate','data-charge-rate inputmode="decimal" type="number" min="0.00000001" step="any" value="'+esc(state.exchange.rate)+'"')+'</label></section><div class="charge-baggage-section">'+'<section data-charge-block>'+baggageTable()+'</section><section data-charge-block>'+table('Fee For Special Baggage',model.groups.special,true)+'<label class="charge-special-name">Special Item Name: '+input('Special Item Name','maxlength="100"')+'</label></section></div><div class="charge-columns charge-bottom"><section data-charge-block>'+table('Upgrade: Economy to Business (I)',model.groups.business)+table('Upgrade: Business to First (F)',model.groups.first,false,false)+'</section><section data-charge-block><table class="charge-table charge-seat charge-seat-table"><caption>First Row</caption><thead><tr><th>Item</th><th>USD</th><th>RMK</th></tr></thead><tbody><tr><td><label>'+check('FIRST ROW','seat0')+' First Row</label></td><td data-charge-usd="seat0"></td><td>'+input('FIRST ROW RMK','class="charge-rmk" maxlength="60"')+'</td></tr><tr><th scope="row">Seat preference</th><td colspan="2"><div class="charge-seat-options"><label>'+check('Window 靠窗','window')+' Window 靠窗</label><label>'+check('Middle 中间','middle')+' Middle 中间</label><label>'+check('Aisle 走道','aisle')+' Aisle 走道</label></div></td></tr></tbody></table><div class="charge-ticket">'+check('Purchase Ticket','ticket')+'<strong>Purchase Ticket</strong><label>'+input('Purchase Ticket RMK','maxlength="80"')+'</label></div></section></div><section class="charge-notice"><h3>旅客须知（Information for Passengers）</h3>'+model.notices.map(([zh,en],i)=>'<div class="charge-notice-row"><span>'+(i+1)+'.</span><p>'+esc(zh)+'<br>'+esc(en)+'</p></div>').join('')+'</section><section class="charge-acknowledgment"><p>'+esc(model.acknowledgment[0])+'</p><p>'+esc(model.acknowledgment[1])+'</p></section><footer class="charge-signature"><span>旅客签字 Passenger Signature: <i></i></span></footer></article>';}
 const layoutEditor=dialog.querySelector('.charge-layout-editor'),layoutToggle=dialog.querySelector('[data-layout-toggle]');
 const blockNames=['Excess baggage','Special baggage','Upgrades','First Row and Purchase Ticket'];
 const slotNames=['Upper left','Upper right','Lower left','Lower right'];
 const defaultLayout=[0,1,2,3];
 const layoutKey='charge-form-layout-v1';
 let layout=defaultLayout.slice(),blocks=[],sizes={};
 try{
  const saved=JSON.parse(localStorage.getItem(layoutKey));
  if(Array.isArray(saved)&&saved.length===4&&defaultLayout.every(index=>saved.includes(index)))layout=saved;
  sizes=JSON.parse(localStorage.getItem(layoutKey+'-sizes'))||{};
 }catch{}
 function applyLayout(move=true){
  const top=preview.querySelector('.charge-baggage-section'),bottom=preview.querySelector('.charge-bottom');
  if(move){
   top.append(...layout.slice(0,2).map(index=>blocks[index]));
   bottom.append(...layout.slice(2).map(index=>blocks[index]));
  }
 }
 function addResizeHandles(){
  for(const [tableIndex,table] of [...preview.querySelectorAll('.charge-table')].entries()){
   const headers=[...table.querySelectorAll('thead th')];
   if(headers.length<2)continue;
   let group=table.querySelector('colgroup');
   if(!group){
    group=document.createElement('colgroup');
    group.append(...headers.map(()=>document.createElement('col')));
    table.querySelector('thead').before(group);
   }
   const columns=[...group.children],key='columns'+tableIndex;
   const apply=widths=>columns.forEach((column,index)=>column.style.width=widths?widths[index]+'%':'');
   const saved=sizes[key];
   if(Array.isArray(saved)&&saved.length===columns.length&&saved.every(width=>Number.isFinite(width)&&width>0))apply(saved);
   for(const [index,header] of headers.slice(0,-1).entries()){
    const handle=document.createElement('button');
    handle.type='button';handle.className='charge-resize-handle';
    handle.setAttribute('aria-label','Resize '+(header.textContent.trim()||'checkbox')+' column in '+table.caption.textContent);
    const widths=()=>headers.map(cell=>100*cell.getBoundingClientRect().width/table.clientWidth);
    const resize=(initial,dx)=>{
     const minimum=100*24/table.clientWidth;
     const change=Math.max(Math.min(0,minimum-initial[index]),Math.min(Math.max(0,initial[index+1]-minimum),100*dx/table.clientWidth));
     const next=initial.slice();next[index]+=change;next[index+1]-=change;
     sizes[key]=next;apply(next);
    };
    const persist=()=>{try{localStorage.setItem(layoutKey+'-sizes',JSON.stringify(sizes));}catch{}};
    handle.onpointerdown=event=>{
     event.preventDefault();handle.setPointerCapture(event.pointerId);
     const initial=widths(),x=event.clientX;
     handle.onpointermove=move=>resize(initial,move.clientX-x);
     handle.onlostpointercapture=()=>{handle.onpointermove=null;persist();};
    };
    handle.onkeydown=event=>{
     if(event.key!=='ArrowLeft'&&event.key!=='ArrowRight')return;
     event.preventDefault();resize(widths(),event.key==='ArrowLeft'?-5:5);persist();
    };
    header.append(handle);
   }
  }
 }
 function renderLayoutEditor(){
  layoutEditor.replaceChildren();
  for(const [slot,name] of slotNames.entries()){
   const label=document.createElement('label'),select=document.createElement('select');
   for(const [index,block] of blockNames.entries())select.add(new Option(block,index));
   select.setAttribute('aria-label',name);
   select.value=layout[slot];
   select.onchange=()=>{
    const other=layout.indexOf(Number(select.value));
    [layout[slot],layout[other]]=[layout[other],layout[slot]];
    saveLayout();
    layoutEditor.querySelectorAll('select')[slot].focus();
   };
   label.append(name,select);layoutEditor.append(label);
  }
  const reset=document.createElement('button');
  reset.type='button';reset.textContent='Reset layout';
  reset.onclick=()=>{layout=defaultLayout.slice();sizes={};for(const column of preview.querySelectorAll('col'))column.style.removeProperty('width');saveLayout();try{localStorage.removeItem(layoutKey+'-sizes');}catch{}layoutEditor.querySelector('button').focus();};
  layoutEditor.append(reset);
 }
 function saveLayout(){
  applyLayout();renderLayoutEditor();
  try{localStorage.setItem(layoutKey,JSON.stringify(layout));}catch{}
 }
 layoutToggle.onclick=()=>{
  layoutEditor.hidden=!layoutEditor.hidden;
  layoutToggle.setAttribute('aria-expanded',String(!layoutEditor.hidden));
  preview.classList.toggle('is-editing-layout',!layoutEditor.hidden);
 };
 function editableText(){
  const paper=preview.querySelector('.charge-paper'),walker=document.createTreeWalker(paper,NodeFilter.SHOW_TEXT),texts=[];let node;
  while((node=walker.nextNode()))if(node.textContent.trim()&&!node.parentElement.closest('[data-charge-usd],[data-charge-base],input,textarea,select,[contenteditable]'))texts.push(node);
  for(const text of texts){const span=document.createElement('span');span.className='charge-editable-text';span.contentEditable='true';span.setAttribute('aria-label','Edit form text: '+text.textContent.trim().slice(0,80));span.textContent=text.textContent;text.replaceWith(span);}
 }
 preview.addEventListener('paste',event=>{if(!event.target.closest('[contenteditable=true]'))return;event.preventDefault();document.execCommand('insertText',false,event.clipboardData.getData('text/plain'));});
 preview.addEventListener('focusout',event=>{if(event.target.matches('[data-charge-rate]')&&rateDirty)void saveDailyRate();});
 function calculate(){if(!state)return;const rate=preview.querySelector('[data-charge-rate]').value;for(const item of model.items){for(const node of preview.querySelectorAll('[data-charge-usd="'+item.id+'"]'))if(!node.contains(document.activeElement))node.textContent=model.dollars(model.usd(item,state.prices,rate));const base=preview.querySelector('[data-charge-base="'+item.id+'"]');if(base&&!base.contains(document.activeElement))base.textContent=state.prices[item.id]?.toLocaleString('en-US')??'';}print.disabled=loading||saving||rateSaving||!state.pricing?.tier||!Number.isFinite(Number(rate))||Number(rate)<=0;}
 preview.addEventListener('input',event=>{if(event.target.matches('[data-charge-rate]'))rateDirty=true;if(!event.target.closest('[contenteditable=true]'))calculate();});
 function close(){if(saving)return;generation++;if(!host)dialog.close();state=null;preview.replaceChildren();editor.hidden=true;toggle.disabled=false;}
 if(!host){closeButton.onclick=close;dialog.addEventListener('cancel',event=>{event.preventDefault();close();});}
 async function exchangeApi(body){return peopleApi('/briefing-api/charge-form/exchange',body);}
 function pricePath(){
  const {flight,date}=window.briefingToolContext;
  const legacy=/^(\d{2})([A-Z]{3})(\d{2})$/.exec(date);
  const iso=legacy?('20'+legacy[3]+'-'+String(['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'].indexOf(legacy[2])+1).padStart(2,'0')+'-'+legacy[1]):date;
  return '/briefing-api/charge-form?'+new URLSearchParams({date:iso,flight});
 }
 async function fetchDefaults(path=pricePath()){
  if(defaultsPending?.path!==path){
   const promise=peopleApi(path).then(async result=>{
    if(!result.pricing)throw Error('Server pricing is unavailable. Reopen Charge Form to retry.');
    if(window.mufcDesktop)result.exchange=await exchangeApi();
    if(cachedState?.exchange.date===result.exchange.date&&cachedState.exchange.revision>result.exchange.revision)result.exchange=cachedState.exchange;
    return result;
   }).finally(()=>{if(defaultsPending?.promise===promise)defaultsPending=null;});
   defaultsPending={path,promise};
  }
  return defaultsPending.promise;
 }
 function applyResult(result,run){
  if(!isOpen()||run!==generation||!state)return;
  if(result.revision<state.revision)return;
  const exchange=result.exchange||state.exchange;
  const currentExchange=exchange.date===state.exchange.date&&exchange.revision<state.exchange.revision?state.exchange:exchange;
  state={...result,exchange:currentExchange};cachedState=state;
  if(!rateDirty)preview.querySelector('[data-charge-rate]').value=currentExchange.rate;
  const {pax,tier}=state.pricing;
  dialog.querySelector('[data-charge-pricing]').textContent=tier
   ? 'J cabin PAX: '+pax+' · '+(tier==='above45'?'45 and above':'44 and below')+' pricing'
   : 'J cabin PAX is unavailable. Save the booking in Departure or sync SY before printing.';
  toggle.hidden=!result.canEdit;toggle.disabled=saving;calculate();
  if(!editor.hidden&&!editorDirty&&result.priceSettings){
   for(const node of editor.querySelectorAll('[data-price-id]'))node.value=result.priceSettings[node.dataset.priceTier][node.dataset.priceId];
   editorRevision=result.revision;
  }else if(!editor.hidden&&editorDirty&&editorRevision!==result.revision){
   status.textContent='Shared prices changed on another client. Cancel and reopen Edit prices to load them before saving.';
  }
 }
 async function refreshSharedPrices(){
  if(refreshing||!isOpen()||loading||saving||document.hidden||(host&&(host.hidden||!host.closest('dialog')?.open)))return;
  const run=generation;refreshing=true;
  try{const result=await fetchDefaults();if(run===generation&&!loading&&!saving)applyResult(result,run);}
  catch(error){if(run===generation&&isOpen())status.textContent='Shared prices could not refresh. '+error.message;}
  finally{refreshing=false;}
 }
 setInterval(()=>void refreshSharedPrices(),3000);
 window.addEventListener('focus',()=>void refreshSharedPrices());
 document.addEventListener('visibilitychange',()=>{if(!document.hidden)void refreshSharedPrices();});
 async function lookupRate(run){const day=today();if(!ratePending||ratePending.date!==day){const promise=exchangeApi().finally(()=>{if(ratePending?.promise===promise)ratePending=null;});ratePending={date:day,promise};}const result=await ratePending.promise;if(state?.exchange.date===result.date&&state.exchange.revision>result.revision)return state.exchange;if(cachedState&&result.date===today())cachedState.exchange=result;if(isOpen()&&run===generation&&state){state.exchange={...result};if(!rateDirty)preview.querySelector('[data-charge-rate]').value=result.rate;calculate();status.textContent=result.status==='available'?'Today’s exchange rate is saved. Form text remains editable.':'XS FSC rate is unavailable. Enter it once to save today’s rate.';}return result;}
 async function saveDailyRate(){if(!state||rateSaving||!rateDirty)return;const rate=preview.querySelector('[data-charge-rate]').value;if(!rate||!Number.isFinite(Number(rate))||Number(rate)<=0)return;const run=generation;rateSaving=true;calculate();try{
   let result;try{result=await exchangeApi({date:today(),revision:state.exchange.revision||0,rate});}catch(error){const latest=await fetchDefaults();if(latest.exchange.source!=='XS FSC')throw error;result=await exchangeApi({date:today(),revision:latest.exchange.revision,rate});}
   if(cachedState)cachedState.exchange=result;if(run===generation&&state){state.exchange=result;rateDirty=false;status.textContent='Today’s exchange rate saved. It will appear automatically when reopened.';}
  }catch(error){if(run===generation)status.textContent=error.message;}finally{rateSaving=false;if(run===generation&&state)calculate();}}
 button.onclick=async()=>{if(!ready||isOpen())return;const run=++generation;rateDirty=false;rateSaving=false;editor.hidden=true;toggle.disabled=false;
  state={prices:{},exchange:cachedState?.exchange.date===today()?cachedState.exchange:{status:'unavailable',date:today(),revision:0,rate:''}};
  preview.innerHTML=sheet();blocks=[...preview.querySelectorAll('[data-charge-block]')];applyLayout();addResizeHandles();renderLayoutEditor();editableText();
  preview.querySelector('[data-charge-rate]').value=state.exchange.rate;
  toggle.hidden=true;loading=true;if(!host)dialog.showModal();calculate();
  status.textContent='Loading shared prices…';dialog.querySelector('[data-charge-pricing]').textContent='';
  try{const result=await fetchDefaults();if(run!==generation||!isOpen())return;loading=false;applyResult(result,run);status.textContent='';if(result.exchange.status!=='available')void lookupRate(run).catch(error=>{if(run===generation)status.textContent=error.message;});}
  catch(error){if(run===generation)status.textContent=error.message;}finally{if(run===generation){loading=false;calculate();}}
 };

 toggle.onclick=()=>{
  if(!state?.priceSettings||saving)return;
  if(!editor.hidden){editor.hidden=true;return;}
  editorRevision=state.revision;
  editorDirty=false;
  const titles={china:'US-CHINA',international:'US-CHINA-INTERNATIONAL',seat:'FIRST ROW',business:'Economy to Business',first:'Business to First',special:'Special Baggage'};
  const fieldset=(key,tier,label)=>'<fieldset><legend>'+titles[key]+label+'</legend>'+model.groups[key].map(item=>
   '<label>'+esc(item.label)+' · '+item.currency+'<input data-price-id="'+item.id+'" data-price-tier="'+tier+'" aria-label="'+esc(item.id+' '+item.currency+' price'+label)+'" type="number" min="0" max="1000000" step="0.01" required value="'+state.priceSettings[tier][item.id]+'"></label>').join('')+'</fieldset>';
  editor.querySelector('div').innerHTML=Object.keys(model.groups).map(key=>key==='business'
   ?fieldset(key,'prices',' · 44 and below')+fieldset(key,'above45',' · 45 and above'):fieldset(key,'prices','')).join('');
  editor.hidden=false;
 };
 editor.addEventListener('input',()=>{editorDirty=true;});
 editor.querySelector('[data-price-cancel]').onclick=()=>{editor.hidden=true;editorDirty=false;};
 editor.onsubmit=async event=>{
  event.preventDefault();if(saving||!state?.priceSettings)return;
  const changes={prices:{},above45:{}},run=generation;
  for(const node of editor.querySelectorAll('[data-price-id]'))changes[node.dataset.priceTier][node.dataset.priceId]=Number(node.value);
  saving=true;calculate();for(const node of editor.querySelectorAll('button,input'))node.disabled=true;
  try{
   const result=await peopleApi(pricePath(),{revision:editorRevision,...changes});
   editorDirty=false;
   if(!resetAfterSave)applyResult(result,run);
   editor.hidden=true;status.textContent='Shared prices saved.';
  }catch(error){status.textContent=error.message;}
  finally{
   saving=false;for(const node of editor.querySelectorAll('button,input'))node.disabled=false;
   toggle.disabled=false;
   if(resetAfterSave){resetAfterSave=false;close();}else calculate();
  }
 };
 print.onclick=async()=>{
  calculate();if(print.disabled)return;
  const run=generation,original=state,priorRate=preview.querySelector('[data-charge-rate]').value;
  loading=true;calculate();
  try{
   const latest=await fetchDefaults();
   if(run!==generation||!isOpen())return;
   applyResult(latest,run);
   if(original.revision!==latest.revision||original.pricing.tier!==latest.pricing.tier||priorRate!==preview.querySelector('[data-charge-rate]').value){
    status.textContent='Pricing or exchange rate changed. Review the updated form before printing.';return;
   }
  }catch(error){if(run===generation)status.textContent=error.message;return;}
  finally{if(run===generation){loading=false;calculate();}}
  if(print.disabled)return;
  const copy=preview.querySelector('.charge-paper').cloneNode(true);for(const handle of copy.querySelectorAll('.charge-resize-handle'))handle.remove();for(const text of copy.querySelectorAll('[contenteditable]')){text.removeAttribute('contenteditable');text.removeAttribute('aria-label');}for(const node of copy.querySelectorAll('input')){const span=document.createElement('span');span.className=node.type==='checkbox'?'charge-print-check':'charge-print-value';span.textContent=node.type==='checkbox'?(node.checked?'☑':'☐'):node.type==='date'&&node.value?[node.value.slice(5,7),node.value.slice(8,10),node.value.slice(0,4)].join('/'):node.value;node.replaceWith(span);}const frame=document.createElement('iframe');frame.className='charge-print-frame';frame.title='Charge Form print';document.body.append(frame);const paper=dialog.querySelector('#charge-paper-size').value==='Letter'?'Letter':'A4';const doc=frame.contentDocument;doc.open();doc.write('<!doctype html><html><head><meta charset="utf-8"><title>China Eastern Charge Form</title><link rel="stylesheet" href="/has/charge-form.css?v=print-spacing"><style>@page{size:'+paper+' portrait;margin:8mm}</style></head><body class="charge-print-document charge-print-'+paper.toLowerCase()+'">'+copy.outerHTML+'</body></html>');doc.close();try{await Promise.all([...doc.images].map(img=>img.decode()));await doc.fonts.ready;await new Promise(resolve=>{if(doc.styleSheets.length>=2)resolve();else frame.onload=resolve;});frame.contentWindow.addEventListener('afterprint',()=>setTimeout(()=>frame.remove(),30000),{once:true});frame.contentWindow.focus();frame.contentWindow.print();}catch{frame.remove();status.textContent='Print preview could not load. Please retry.';}};
 let flightScope,resetAfterSave=false;
 const updateDirection=event=>{ready=event.detail.ready&&event.detail.direction==='departure'&&!new URLSearchParams(location.search).has('quick')&&!new URLSearchParams(location.search).has('embed');button.hidden=!ready;const scope=ready?event.detail.flight+'|'+event.detail.date:'';
 if(isOpen()&&(!ready||flightScope!==scope)){if(saving)resetAfterSave=true;else close();}
 flightScope=scope;if(!event.detail.ready)cachedState=null;};
 window.addEventListener('briefing-direction',updateDirection);
 updateDirection({detail:window.briefingToolContext});
})();
