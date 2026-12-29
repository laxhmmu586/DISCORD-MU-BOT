'use strict';
// Profile for @mu.com logins: they have no employee record, so the page is only their own photo.
// The same change as has/public/profile.js, flight-account.js, dashboard-profile.js and profile.html,
// made on the bundled 3.0.0 texts. Needs the server's /profile-api with `account`.
const fs = require('node:fs'), path = require('node:path');
const showExternal = fs.readFileSync(path.join(__dirname, '../../../has/public/profile.js'), 'utf8').replace(/\r/g, '').match(/ \/\/ An @mu\.com login has no employee record[\s\S]*?\n \}\n(?= function showLink)/)[0];
module.exports = {
  'profile.html': [['<style>.has-expired{', '<style>.profile-page .profile-dashboard[hidden],.profile-edit-dialog .profile-fields[hidden],.profile-edit-dialog button[hidden]{display:none!important}.has-expired{']],
  'dashboard-profile.js': [
    [`link.hidden=/^[^@\\s]+@mu\\.com$/i.test(user.email||'')&&(user.email||'').trim().toLowerCase()!=='lake@mu.com';`, 'link.hidden=false;'],
    ['if(result.profile)render(result.profile,user);', 'if(result.profile)render(result.profile,user);else if(result.account?.avatar)render({avatar:result.account.avatar},user);'],
  ],
  'flight-account.js': [
    ['      const original=rememberBrand(link);', `      const original=rememberBrand(link);
      // On the Profile page of an @mu.com login the logo is the way back to Flights.
      if(user&&!profileAllowed&&/^\\/profile(\\.html)?$/.test(location.pathname)){link.setAttribute('href','/flights.html');link.setAttribute('aria-label','Open Flights');link.hidden=false;continue;}`],
    ['  function renderProfile(profile,user=auth?.currentUser){', "  let externalAvatar='';\n  function renderProfile(profile,user=auth?.currentUser){"],
    ["if(profile?.avatar){const img=document.createElement('img');img.alt='';img.src=profile.avatar;", "const picture=profile?.avatar||externalAvatar;if(picture){const img=document.createElement('img');img.alt='';img.src=picture;"],
    ["  window.addEventListener('employee-profile-updated',event=>renderProfile(event.detail));", "  window.addEventListener('employee-profile-updated',event=>renderProfile(event.detail));\n  window.addEventListener('external-avatar-updated',event=>{externalAvatar=event.detail;renderProfile(null);});"],
    ['const generation=++profileGeneration;activeScope=null;', "const generation=++profileGeneration;activeScope=null;externalAvatar='';"],
    ['    profileButton.hidden=!allowed;', '    profileButton.hidden=!user;'],
    ["    if(user&&!allowed&&location.pathname==='/profile'){location.replace('/flights.html');return;}", ''],
    ['      else if(!/^[^@\\s]+@mu\\.com$/i.test', "      else if(result.state==='external'){externalAvatar=result.account?.avatar||'';renderProfile(null,user);}\n      else if(!/^[^@\\s]+@mu\\.com$/i.test"],
  ],
  'profile.js': [
    [" function openEditor(){if(!data?.profile)return;if(!dirty)status.textContent='';if(!editor.open)editor.showModal();field('nickname').focus();}", " const external=()=>data?.state==='external';\n const display=result=>result.state==='external'?showExternal(result):show(result);\n function openEditor(){if(!data?.profile&&!external())return;if(!dirty)status.textContent='';if(!editor.open)editor.showModal();field(external()?'choose-avatar':'nickname').focus();}"],
    ['if(saving)return;show(data);status', 'if(saving)return;display(data);status'],
    ['return;}show(data);status', 'return;}display(data);status'],
    [' function showLink(result){', showExternal + ' function showLink(result){'],
    ["if(result.state==='external'){field('profile-content').hidden=true;", "if(result.state==='external'&&result.account){showExternal(result);status.textContent='';return;}if(result.state==='external'){field('profile-content').hidden=true;"],
    ['event.preventDefault();if(saving)return;saving=true;', 'event.preventDefault();if(saving)return;if(external()&&avatar===undefined){editor.close();return;}saving=true;'],
    ["const body={revision:data.revision,nickname:field('nickname').value};", "const body=external()?{}:{revision:data.revision,nickname:field('nickname').value};"],
    ["show(await employeeProfileApi('',body));", "display(await employeeProfileApi('',body));"],
    ["if(user&&/^[^@\\s]+@mu\\.com$/i.test(user.email||'')&&(user.email||'').trim().toLowerCase()!=='lake@mu.com'){location.replace('/flights.html');return;}", ''],
  ],
};
