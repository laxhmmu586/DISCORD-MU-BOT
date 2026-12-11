'use strict';
function createStore(db){
 db.exec('CREATE TABLE IF NOT EXISTS reissue_reports(key TEXT PRIMARY KEY,date TEXT NOT NULL,passenger TEXT NOT NULL,old_ticket TEXT NOT NULL,new_ticket TEXT NOT NULL,issued_at TEXT NOT NULL,locator TEXT NOT NULL,remark TEXT NOT NULL DEFAULT \'\',actor TEXT NOT NULL);CREATE INDEX IF NOT EXISTS reissue_reports_date ON reissue_reports(date)');
 const validDate=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&new Date(d+'T12:00:00Z').toISOString().slice(0,10)===d;
 const normalize=r=>{const date=String(r.date||''),passenger=String(r.passenger||'').trim().toUpperCase(),oldTicket=String(r.oldTicket||'').replace(/-/g,''),newTicket=String(r.newTicket||'').replace(/-/g,'');if(!validDate(date)||!/^[A-Z][A-Z .'()-]*\/[A-Z][A-Z .'()-]*$/.test(passenger)||passenger.length>160||!/^\d{13}$/.test(oldTicket)||!/^\d{13}$/.test(newTicket)||oldTicket===newTicket)throw Error('Invalid reissue record.');return {key:oldTicket+'>'+newTicket,date,passenger,oldTicket,newTicket,issuedAt:String(r.issuedAt||date).slice(0,40),locator:String(r.locator||'').toUpperCase().slice(0,6)};};
 return require('./reissueRecordEditing').createStore(db,normalize);
}
function mount(app){let store;const local=()=>store ||=createStore(require('./reportSqlite').local().db);
 // LakeTerm submits new records without an interactive sign-in or sync grant.
 // This endpoint can only insert validated, immutable issue identities. Reading,
 // adding through MUFC, and editing remarks retain approved Desktop sign-in.
 const submissions=new Map();
 app.post('/reissue-submit',(req,res)=>{try{const now=Date.now(),ip=String(req.ip||req.socket?.remoteAddress||'unknown');for(const [key,value] of submissions)if(value.until<now)submissions.delete(key);const bucket=submissions.get(ip)||{until:now+60000,count:0};if(++bucket.count>60)return res.status(429).json({error:'Submission limit reached; automatic retry will continue.'});submissions.set(ip,bucket);res.set('Cache-Control','no-store').json(local().put(req.body?.rows,'LakeTerm'));}catch(e){res.status(400).json({error:e.message});}});
 const handler=fn=>async(req,res)=>{try{const user=req.desktopUser||await require('./has/server/pbbAuth').authenticate(req);if(!user?.uid)return res.status(401).json({error:'Employee sign-in required.'});res.set('Cache-Control','no-store');res.json(await fn(req,user));}catch(e){res.status(e.status||400).json({error:e.message});}};
 app.get('/reissue-report',handler(req=>({rows:local().query(req.query)})));
 app.post('/reissue-report/sync',handler((req,user)=>{const result=local().put(req.body?.rows,user.uid,{manual:req.body?.manual===true});return {...result,records:result.keys.map(key=>local().find(key))};}));
 app.post('/reissue-report/remark',handler((req,user)=>local().remark(req.body?.key,req.body?.remark,req.body?.revision,user.uid)));
 app.post('/reissue-report/edit',handler((req,user)=>local().edit(req.body||{},user.uid)));
 app.post('/reissue-report/delete',handler((req,user)=>local().remove(req.body||{},user.uid)));
}
module.exports={createStore,mount};
