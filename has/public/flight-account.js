(() => {
  const host=document.querySelector('#flight-account');
  if(!host) return;
  const auth=window.firebase?.apps?.length && window.firebase?.auth ? firebase.auth() : null;
  let profileGeneration=0;
  let activeScope=null;
  window.workspaceHeaders=()=>activeScope?{'X-Workspace-Account':JSON.stringify(activeScope)}:{};
  const brandSelector='header a.home-brand,header a.profile-brand,header a.has-brand,header a.flight-brand,header a.brand';
  const brandDefaults=new WeakMap();
  function rememberBrand(link){if(!brandDefaults.has(link))brandDefaults.set(link,{href:link.getAttribute('href'),label:link.getAttribute('aria-label'),hidden:link.hidden});return brandDefaults.get(link);}
  document.querySelectorAll(brandSelector).forEach(rememberBrand);
  function updateBrandDestination(profile,user){
    const normalize=value=>String(value||'').trim().toUpperCase();
    const member=Boolean(user&&profile)&&(profile.canOpenFlights??[profile,...(Array.isArray(profile.additionalAccounts)?profile.additionalAccounts:[])].some(scope=>normalize(scope.station)==='LAX'&&normalize(scope.account)==='MU'));
    const profileAllowed=Boolean(user)&&(!/^[^@\s]+@mu\.com$/i.test(user.email||'')||['lax@mu.com','lake@mu.com'].includes(String(user.email||'').trim().toLowerCase()));
    for(const link of document.querySelectorAll(brandSelector)){
      const original=rememberBrand(link);
      // On the Profile page of an @mu.com login the logo is the way back to Flights.
      if(user&&!profileAllowed&&/^\/profile(\.html)?$/.test(location.pathname)){link.setAttribute('href','/flights.html');link.setAttribute('aria-label','Open Flights');link.hidden=false;continue;}
      if(member){link.setAttribute('href','/flights.html');link.setAttribute('aria-label','Open Flights');link.hidden=false;}
      else{if(original.href===null)link.removeAttribute('href');else link.setAttribute('href',original.href);if(original.label===null)link.removeAttribute('aria-label');else link.setAttribute('aria-label',original.label);link.hidden=original.href==='/profile'?!profileAllowed:original.hidden;}
    }
  }
  window.addEventListener('workspace-profile',event=>updateBrandDestination(event.detail.profile,event.detail.user));

  const loginOriginKey='mufc_login_origin';
  const readLoginOrigin=()=>{for(const storageName of ['localStorage','sessionStorage']){try{const value=window[storageName].getItem(loginOriginKey);if(value)return value;}catch{}}return '';};
  host.innerHTML=`<button class="login-button" type="button" aria-label="Open login menu" aria-expanded="false" aria-controls="flight-login-menu"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 12.5a4.25 4.25 0 1 0 0-8.5 4.25 4.25 0 0 0 0 8.5Z"/><path d="M4.25 20.25a8.25 8.25 0 0 1 15.5 0"/></svg><span class="flight-account-name">Account</span><span aria-hidden="true">⌄</span></button><div class="login-menu" id="flight-login-menu" hidden><div class="login-user"><span>LOGGED IN AS</span><strong id="current-user">Checking session…</strong></div><button id="change-password" type="button">CHANGE PASSWORD</button><button id="enable-notifications" type="button">Enable Notifications</button><button id="logout" type="button">LOGOUT</button></div>`;
  const pushScript=document.createElement('script');pushScript.src='/has/push-notifications.js?v=20261101-mobile-only';document.head.append(pushScript);
  if(!document.querySelector('link[rel=manifest]')){const manifest=document.createElement('link');manifest.rel='manifest';manifest.href='/has/push-manifest.webmanifest';document.head.append(manifest);}
  const style=document.createElement('style');
  style.textContent=`.flight-account{position:relative;gap:0}.flight-account .login-button{display:flex;align-items:center;gap:12px;max-width:100%;border:0;background:none;color:#f3f7ff;width:auto;height:44px;cursor:pointer}.flight-account-name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:13px}.flight-account .login-button svg{flex:none;width:30px;height:30px;border:0;border-radius:0;padding:0;stroke-width:2.1;stroke-linecap:round}.flight-account .login-menu{position:absolute;right:0;top:50px;width:270px;z-index:20;border:1px solid #72889d66;background:#020e18;box-shadow:0 12px 30px #0009}.login-user{padding:18px;display:grid;gap:6px}.login-user span{font-size:11px;font-weight:700;letter-spacing:1px;color:#9aaab8}.login-user strong{font-size:14px;overflow-wrap:anywhere}.login-menu button{display:block;width:100%;padding:15px 18px;color:#fff;background:none;border:0;border-top:1px solid #72889d44;text-align:left;font-weight:700;cursor:pointer}.login-menu button[hidden]{display:none!important}.login-menu button:hover{background:#1a3550}.flight-password{color:#f3f7ff;background:#061626;border:1px solid #6b91b3;border-radius:12px;padding:24px;width:min(430px,90vw)}.flight-password::backdrop{background:#0009}.flight-password label{display:block;margin:15px 0}.flight-password input{display:block;width:100%;margin-top:8px;padding:10px;color:#fff;background:#020b14;border:1px solid #6885a1}.flight-password button{padding:10px 16px;border:1px solid #83acd2;border-radius:6px;background:#12365a;color:#fff;cursor:pointer}.flight-password #password-status{line-height:1.5}`;
  document.head.append(style);
  const menu=host.querySelector('.login-menu'),button=host.querySelector('.login-button');
  const close=()=>{menu.hidden=true;button.setAttribute('aria-expanded','false');};
  button.onclick=()=>{menu.hidden=!menu.hidden;button.setAttribute('aria-expanded',String(!menu.hidden));};
  document.addEventListener('click',event=>{if(!host.contains(event.target))close();});
  document.addEventListener('keydown',event=>{if(event.key==='Escape')close();});
  const profileButton=document.createElement('button');profileButton.type='button';profileButton.hidden=true;profileButton.textContent='PROFILE';profileButton.onclick=()=>location.assign('/profile');host.querySelector('#change-password').before(profileButton);
  const avatar=document.createElement('span');avatar.className='flight-user-avatar';avatar.setAttribute('aria-hidden','true');host.querySelector('svg').replaceWith(avatar);
  let pbbAccountLink=null,pbbAccountScope=null;
  if(document.getElementById('has-view')){pbbAccountLink=document.createElement('a');pbbAccountLink.className='pbb-account-destination';pbbAccountLink.href='/home';pbbAccountLink.append(avatar,host.querySelector('.flight-account-name'));button.before(pbbAccountLink);button.setAttribute('aria-label','Open account menu');}
  function pbbDestination(scope){if(pbbAccountLink){pbbAccountLink.href=scope?.station==='LAX'&&scope?.account==='MU'?'/flights.html':'/home';pbbAccountLink.setAttribute('aria-label',scope?.station==='LAX'&&scope?.account==='MU'?'Open Flights':'Open Home');}}
  window.addEventListener('has-pbb-scope',event=>{pbbAccountScope=event.detail;pbbDestination(pbbAccountScope);});
  style.textContent+='.flight-user-avatar{display:grid;place-items:center;flex:none;width:32px;height:32px;border-radius:50%;background:#254965;color:#fff;font-size:13px;font-weight:700;border:1px solid #84b1d4;overflow:hidden}.flight-user-avatar img{width:100%;height:100%;object-fit:cover}';
  // An @mu.com login without an employee record: the server says whether it may view the Schedule and the Briefing.
  let scheduleViewer='',briefingViewer='',externalAvatar='';
  async function checkScheduleViewer(user,generation){
    if(!/^[^@\s]+@mu\.com$/i.test(user.email||'')||String(user.email).toLowerCase()==='lake@mu.com')return;
    const allowed=async path=>{try{return (await fetch((window.MU_API_BASE||'https://api.mufcapp.net').replace(/\/$/,'')+path,{cache:'no-store',headers:{Authorization:'Bearer '+await user.getIdToken()}})).ok;}catch{return false;}};
    const [schedule,briefing]=await Promise.all(['/staff-schedule-api/revision','/briefing-api/quick-tasks'].map(allowed));
    if(generation!==profileGeneration)return;if(schedule)scheduleViewer=user.uid;if(briefing)briefingViewer=user.uid;
    if((schedule||briefing)&&!window.workspaceProfile?.profile)renderProfile(null,user);
  }
  function renderProfile(profile,user=auth?.currentUser){
    const viewsSchedule=Boolean(user&&scheduleViewer===user.uid),viewsBriefing=Boolean(user&&briefingViewer===user.uid);
    pbbDestination(pbbAccountScope||profile);
    const glassNavigation=document.body.classList.contains("workspace-glass")||document.body.classList.contains("home-page");
    const externalMu=/^[^@\s]+@mu\.com$/i.test(String(user?.email||'').trim())&&!['lax@mu.com','lake@mu.com'].includes(String(user?.email||'').trim().toLowerCase());document.body.classList.toggle('mu-external-services',externalMu);
    for(const nav of document.querySelectorAll('.profile-sidebar nav,.workspace-features')){
      let schedule=nav.querySelector('[data-schedule-nav]');
      if(!schedule){const profileLink=nav.querySelector('a[href="/profile"]');if(profileLink){schedule=document.createElement('a');schedule.href='/schedule';schedule.dataset.scheduleNav='';schedule.innerHTML=glassNavigation?'<span class="art-icon icon-schedule" aria-hidden="true"></span><span>Schedule</span>':'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M7 3v4m10-4v4M3 11h18M7 15h2m4 0h2"/></svg><span>Schedule</span>';profileLink.after(schedule);}}
      const profileLink=nav.querySelector('a[href="/profile"],a[data-briefing-nav]');
      if(profileLink){profileLink.href='/briefing';profileLink.dataset.briefingNav='';profileLink.innerHTML=glassNavigation?'<span class="art-icon icon-briefing" aria-hidden="true"></span><span>Briefing</span>':'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 3h12v18H6zM9 8h6m-6 4h6m-6 4h4"/></svg><span>Briefing</span>';profileLink.classList.remove('is-active');profileLink.removeAttribute('aria-current');profileLink.hidden=!viewsBriefing&&!(profile?.canViewOperations??(profile?.station==='LAX'&&profile?.account==='MU'));if(location.pathname==='/briefing'){profileLink.classList.add('is-active');profileLink.setAttribute('aria-current','page');}}
      if(schedule){const testAccount=[profile?.loginId,profile?.email,profile?.companyEmail,user?.email].some(v=>String(v||'').trim().toLowerCase()==='test@hm.com');const excluded=!testAccount&&[profile?.name,profile?.nickname].some(value=>['DEMOHAS','HASOPSRAMP'].includes(String(value||'').toUpperCase().replace(/[^A-Z0-9]/g,'')));schedule.hidden=excluded||!viewsSchedule&&!(profile?.canViewOperations??(profile?.station==='LAX'&&profile?.account==='MU'));if(location.pathname==='/schedule'){schedule.classList.add('is-active');schedule.setAttribute('aria-current','page');}}
    }
    // The @mu.com layout hides the phone-only links; these are their way to the Briefing and the Schedule.
    for(const [views,path] of [[viewsBriefing,'/briefing'],[viewsSchedule,'/schedule']])if(views)document.querySelector('.flight-services a[href="'+path+'"]')?.classList.remove('flight-service-mobile');
    for(const link of document.querySelectorAll('[data-flight-workspace-service]'))link.hidden=(externalMu||!(profile?.station==='LAX'&&profile?.account==='MU'))&&!(viewsSchedule&&link.getAttribute('href')==='/schedule'||viewsBriefing&&link.getAttribute('href')==='/briefing');
    for(const link of document.querySelectorAll('a[href="/has-form"]'))link.hidden=!profile?.canViewForm;
    window.workspaceProfile={profile,user};window.dispatchEvent(new CustomEvent('workspace-profile',{detail:{profile,user}}));
    const label=profile?.nickname||profile?.name||user?.displayName||'Account';host.querySelector('#current-user').textContent=label;host.querySelector('.flight-account-name').textContent=label;
    avatar.replaceChildren();const picture=profile?.avatar||externalAvatar;if(picture){const img=document.createElement('img');img.alt='';img.src=picture;avatar.append(img);}else avatar.textContent=label.split(/\s+/).slice(0,2).map(part=>part[0]).join('').toUpperCase();
  }
  const headerScript=document.createElement('script');headerScript.src='/workspace-header.js?v=20261222-mu-schedule';document.head.append(headerScript);
  window.addEventListener('employee-profile-updated',event=>renderProfile(event.detail));
  window.addEventListener('external-avatar-updated',event=>{externalAvatar=event.detail;renderProfile(null);});
  auth?.onAuthStateChanged(async user=>{
    const generation=++profileGeneration;activeScope=null;externalAvatar='';try{if(user)activeScope=JSON.parse(sessionStorage.getItem('workspace-account:'+user.uid)||'null');}catch{}
    const allowed=Boolean(user)&&(!/^[^@\s]+@mu\.com$/i.test(user.email||'')||['lax@mu.com','lake@mu.com'].includes((user.email||'').trim().toLowerCase()));
    profileButton.hidden=!user;
    document.querySelectorAll('a[href="/profile"]').forEach(link=>{link.hidden=!allowed;});
    renderProfile(null,user);if(!user)return;void checkScheduleViewer(user,generation);
    try{
      const response=await fetch((window.MU_API_BASE||'https://api.mufcapp.net').replace(/\/$/,'')+'/profile-api',{cache:'no-store',headers:{Authorization:'Bearer '+await user.getIdToken()}});const result=await response.json();
      if(generation!==profileGeneration)return;
      if(!response.ok)throw Error(result.error||'Unable to load account.');
      if(result.state==='ready'||(result.profile&&!user.providerData.some(item=>item.providerId==='google.com')))renderProfile(result.profile,user);
      else if(result.state==='external'){externalAvatar=result.account?.avatar||'';renderProfile(null,user);}
      else if(!/^[^@\s]+@mu\.com$/i.test(user.email||'')&&user.providerData.some(item=>item.providerId==='google.com')&&location.pathname!=='/profile')location.replace('/login.html');
    }catch(error){if(generation===profileGeneration&&!/^[^@\s]+@mu\.com$/i.test(user.email||'')&&user.providerData.some(item=>item.providerId==='google.com')&&location.pathname!=='/profile')location.replace('/login.html');}
  });
  async function logout(){
    const loginOrigin=readLoginOrigin();
    const target=loginOrigin==='has'?'/has-login.html':'/login.html';
    try{await window.mufcDisablePush?.();}catch{alert('Could not disconnect notifications for this device. Please retry logout.');return;}
    window.setMufcFlight?.(null);
    for(const store of [localStorage,sessionStorage]) for(const key of ['mufc_allow_app_entry','mufc_auth_session_started_at','mufc_auth_last_activity_at',loginOriginKey]) { try{store.removeItem(key);}catch{} }
    try { if(auth?.currentUser) await auth.signOut(); } finally { location.replace(target); }
  }
  host.querySelector('#logout').onclick=logout;
  const dialog=document.createElement('dialog');dialog.className='flight-password';
  dialog.innerHTML=`<form><h2>Change Password</h2><label>New password<input id="flight-new-password" type="password" autocomplete="new-password" minlength="6" required></label><label>Confirm password<input id="flight-confirm-password" type="password" autocomplete="new-password" minlength="6" required></label><p id="password-status" role="status"></p><button id="flight-save-password" type="submit">Update password</button> <button id="flight-close-password" type="button">Close</button></form>`;
  document.body.append(dialog);
  const status=dialog.querySelector('#password-status');
  host.querySelector('#change-password').onclick=()=>{
    close();dialog.querySelector('form').reset();
    const signedIn=Boolean(auth?.currentUser);
    status.textContent=signedIn?'':'Please sign in to change your password.';
    dialog.querySelectorAll('input,#flight-save-password').forEach(el=>el.disabled=!signedIn);
    dialog.showModal();
  };
  dialog.querySelector('#flight-close-password').onclick=()=>dialog.close();
  dialog.querySelector('form').onsubmit=async event=>{
    event.preventDefault();const password=dialog.querySelector('#flight-new-password').value;
    if(password!==dialog.querySelector('#flight-confirm-password').value){status.textContent='Passwords do not match.';return;}
    const save=dialog.querySelector('#flight-save-password');save.disabled=true;
    try {
      if(!auth?.currentUser)throw new Error('Please sign in first.');
      if(String(auth.currentUser.email||'').toLowerCase()==='test@hm.com')throw new Error('This is a demo account. Its password cannot be changed.');
      await auth.currentUser.updatePassword(password);await logout();
    } catch(error) {status.textContent=error.code==='auth/requires-recent-login'?'Please sign in again before changing your password.':error.message;}
    finally{save.disabled=false;}
  };
})();
