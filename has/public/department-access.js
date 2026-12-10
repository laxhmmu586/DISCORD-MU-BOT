(() => {
 if(window.departmentAccessStarted)return;window.departmentAccessStarted=true;
 let auth=null,generation=0;
 const hr=()=>document.querySelectorAll('.top-nav [data-department="hr"]');
 const qa=()=>document.querySelectorAll('.top-nav a[data-department="qa"]');
 function setAccess(canHr,canQa=false){for(const link of hr()){link.setAttribute('aria-disabled',String(!canHr));link.tabIndex=canHr?0:-1;if(canHr)link.setAttribute('href',link.dataset.departmentHref||'/admin');else link.removeAttribute('href');}for(const link of qa()){link.setAttribute('aria-disabled',String(!canQa));link.tabIndex=canQa?0:-1;if(canQa)link.href='/QA';else link.removeAttribute('href');}}
 document.addEventListener('click',event=>{if(event.target.closest('.top-nav [aria-disabled="true"]')){event.preventDefault();event.stopImmediatePropagation();}},true);
 async function refresh(){const run=++generation;setAccess(false);const user=auth?.currentUser;if(!user)return;try{const token=await user.getIdToken(),headers={...(window.workspaceHeaders?.()||{}),Authorization:'Bearer '+token};const read=async path=>{const response=await fetch((window.MU_API_BASE||'https://api.mufcapp.net').replace(/\/$/,'')+path,{cache:'no-store',headers,signal:AbortSignal.timeout(15000)});return response.ok?response.json():null;};const results=await Promise.allSettled([read('/employee-admin-api/access'),...(document.querySelector('[data-department="qa"]')?[read('/has-pbb-api/dashboard/qa-access')]:[])]);if(run!==generation||auth.currentUser!==user)return;const hrData=results[0].status==='fulfilled'?results[0].value:null;setAccess(hrData?.canAccess===true,results[1]?.status==='fulfilled'&&results[1].value?.canAccess===true);}catch{if(run===generation)setAccess(false);}}
 function start(){setAccess(false);if(window.firebase?.apps?.length&&typeof firebase.auth==='function'){auth=firebase.auth();auth.onAuthStateChanged(refresh);}}
 window.addEventListener('workspace-profile',()=>{if(auth)refresh();});
 if(document.readyState==='complete')start();else window.addEventListener('load',start,{once:true});
 setAccess(false);
})();
