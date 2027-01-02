const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

// These files are packaged with Desktop, never served by the public API host.
const privateFiles = ['index.html','report.html','report.js','reports.html','cbs.html','cbs.js'];
function normalized(value) {
  try { return decodeURIComponent(value).replace(/\\/g,'/').replace(/\/{2,}/g,'/').toLowerCase(); } catch { return ''; }
}
function privatePage(value) {
  const p=normalized(value).replace(/\/$/,'');
  return privateFiles.some(name=>p==='/'+name||p==='/public/'+name||p==='/public/public/'+name||p==='/has/'+name)
    || /^\/(?:public\/)?(?:index|report|reports|cbs|lbs)$/.test(p);
}
function removedPage(value) { return /^(?:\/public){0,2}(?:\/has)?\/info(?:\.html|\.js|-access\.js)?\/?$/.test(normalized(value)); }
function privateApi(p) {
  return /^\/(?:nextday-info\/|record-scan|flight-day-sync|flight-email-checks|desktop-access|search|dashboard-snapshot|flight-sy|sy-live-stream|flight-telex|notes|security-reviews|warning-acknowledgements|stored-report|reports\/|sales-report\/|seat-control(?:\/|$)|(?:reissue|refuse|case|seat-request|sales-details|vip|psm|inad|spml|wch|miss-connection|test-baggage|bagroom)-report|pbb-api(?:\/|$)|test-baggage(?:\/|$)|cbs-(?!scan(?:2)?(?:\/|$)))/i.test(p);
}
// LBS (baggage management) APIs: what an LBS-only iPhone may call.
function lbsApi(p) { return /^\/(?:cbs-|test-baggage(?:\/|$))/i.test(p); }
// Notes, Broadcast and the app's Report page: what the iPhone app of any employee may call, without an
// administrator having signed in on it (LAKE, 2027-01-01). Only the calls that page makes: /desktop-access,
// the AUTH remarks and photos, Reissue edits and deletes and the other reports still need an approved device.
// Who may change Notes is decided by notesBook.js.
function employeeAppApi(p,method) {
  return /^\/notes-(?:book|broadcast)(?:\/|$)/i.test(p)
    ||method==='GET'&&/^\/(?:reports\/version|sales-report\/(?:meta|download)|(?:vip|inad|sales-details|reissue|case|seat-request)-report|case-report\/(?:attachment\/[^/]+\/\d|comments\/[^/]+|comment-photo\/[^/]+))\/?$/i.test(p)
    ||method==='POST'&&/^\/(?:reissue-report\/remark|case-report\/comments(?:\/delete)?)\/?$/i.test(p);
}
function webBaggageApi(p,method,body) {
  return method==='GET'&&/^\/test-baggage\/[a-z0-9]{2}\d{6}\/?$/i.test(p)
    ||method==='POST'&&(/^\/test-baggage\/?$/i.test(p)||/^\/test-baggage\/[a-z0-9]{2}\d{6}\/update\/?$/i.test(p))
    ||method==='POST'&&/^\/cbs-worldtracer-cases\/?$/i.test(p)
    ||method==='GET'&&/^\/cbs-unresolved-baggage\/?$/i.test(p)
    ||method==='POST'&&/^\/cbs-unresolved-baggage\/[1-9]\d*\/update\/?$/i.test(p)&&body?.action==='exchange';
}
// What the Flight Control page reads. Any employee may read these without an approved device.
// Reports, other searches, sending NEXTDAY INFO and acknowledging warnings still need one.
function flightControlRead(req) {
  return req.method==='GET'&&(/^\/(?:dashboard-snapshot|flight-sy|sy-live-stream|warning-acknowledgements|cbs-missing-bags)\/?$/i.test(req.path)
    ||/^\/search\/?$/i.test(req.path)&&/^SY(?:\s|\/|$)/i.test(String(req.query?.q||'')));
}
const digest=value=>crypto.createHash('sha256').update(value||'').digest('hex');
function message({method,url,time,nonce,authorization,body}) {
  return ['MUFC-DESKTOP-1',method.toUpperCase(),url,time,nonce,digest(authorization),digest(body)].join('\n');
}
function staticGuard(req,res,next) {
  if(removedPage(req.path))return res.status(410).set('Cache-Control','no-store').json({error:'This page has been removed.'});
  if(privatePage(req.path))return res.status(403).set('Cache-Control','no-store').json({error:'Use MUFC Desktop on an approved computer.'});
  next();
}
function createApiGuard({devicesFile=process.env.MUFC_DESKTOP_DEVICES_FILE||path.join(__dirname,'data','desktop-devices.json'),authenticate=require('./has/server/pbbAuth').authenticate,isEmployee=require('./has/server/pbbAuth').isEmployee,now=Date.now}={}) {
  const used=new Map();let emailHandler;
  return async(req,res,next)=>{
    if(req.path==='/desktop-device-enroll')return require('./desktopEnrollment').createEnrollmentHandler({devicesFile,authenticate,now,used})(req,res);
    // The passenger PIR form shares this URL with the protected staff case list.
    if(req.method==='POST'&&/^\/cbs-cases\/?$/i.test(req.path))return next();
    if(!privateApi(req.path)||req.method==='OPTIONS')return next();
    res.set('Cache-Control','private, no-store');
    if(webBaggageApi(req.path,req.method,req.body)){
      try { req.baggageUser=await authenticate(req); }
      catch { return res.status(401).json({error:'Employee sign-in required.',code:'SIGN_IN_REQUIRED'}); }
      return next();
    }
    // The App Store review account reads Flight Control and Report without an approved device.
    // Its sign-in is verified here; it stays read-only and masked (reviewAccount.js).
    if(req.reviewAccount){
      const user=await authenticate(req).catch(()=>null);
      if(user&&require('./reviewAccount').deviceFree(req,user.email)){req.desktopUser=user;return next();}
    }
    if(!req.reviewAccount&&flightControlRead(req)){
      const user=await authenticate(req).catch(()=>null);
      if(user&&isEmployee(user)){req.desktopUser=user;return next();}
    }
    try {
      // A web login, Origin or User-Agent is never proof of an approved device.
      const id=req.get('X-MUFC-Device'),time=req.get('X-MUFC-Time'),nonce=req.get('X-MUFC-Nonce'),signature=req.get('X-MUFC-Signature');
      const at=now();
      if(!id||!/^\d{13}$/.test(time||'')||Math.abs(at-Number(time))>60000||!/^[-\w]{20,100}$/.test(nonce||'')||!signature)throw Error('device');
      const devices=JSON.parse(fs.readFileSync(devicesFile,'utf8'));
      const device=devices[id];
      if(!device||device.revoked||!device.publicKey)throw Error('device');
      for(const [key,expires] of used)if(expires<at)used.delete(key);
      const key=id+':'+nonce;
      if(used.has(key))throw Error('replay');
      const signed=message({method:req.method,url:req.originalUrl,time,nonce,authorization:req.get('Authorization'),body:req.rawBody});
      if(!crypto.verify(null,Buffer.from(signed),device.publicKey,Buffer.from(signature,'base64url')))throw Error('signature');
      used.set(key,at+120000);
      req.desktopUser=await authenticate(req);
      if(device.allowedEmails?.length&&!device.allowedEmails.includes(req.desktopUser.email.toLowerCase()))throw Error('account');
      // The review account keeps its own rule above: its downloads and Notes are not masked.
      const open=lbsApi(req.path)||!req.reviewAccount&&employeeAppApi(req.path,req.method)&&isEmployee(req.desktopUser);
      if(device.scope==='lbs'&&!open)return res.status(403).json({error:'This needs approval: an administrator must sign in to MUFC on this iPhone once. / 此功能需要管理员在这台 iPhone 上登录一次。',code:'DESKTOP_REQUIRED'});
      if(req.path==='/flight-email-checks'){
        if(req.method!=='POST')return res.status(405).json({error:'Use POST for email checks.'});
        emailHandler ||= require('./terminalEmailChecks').createHandler(require('./googleDrive'));
        return emailHandler(req,res);
      }
      next();
    } catch { return res.status(403).json({error:'Approved MUFC Desktop computer and employee sign-in required.',code:'DESKTOP_REQUIRED'}); }
  };
}
const captureBody=(req,_res,buffer)=>{req.rawBody=buffer;};
module.exports={privateFiles,privatePage,removedPage,privateApi,lbsApi,employeeAppApi,webBaggageApi,staticGuard,createApiGuard,captureBody,message,digest};
