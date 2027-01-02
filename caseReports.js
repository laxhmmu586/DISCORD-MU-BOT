'use strict';
// Case: special events of the day. Staff write them in the app (Form > Case, sign-in only); the text of a
// record may be added. They are read in the app's Report, which is open for every employee on the
// iPhone app (employeeAppApi in desktopProtection.js).
const {screenText}=require('./refuseReports');
const fail=(message,status=400)=>Object.assign(Error(message),{status});
const validDate=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&!Number.isNaN(Date.parse(d+'T12:00:00Z'))&&new Date(d+'T12:00:00Z').toISOString().slice(0,10)===d;
// The day in Los Angeles, whatever the phone's clock says.
const today=now=>new Intl.DateTimeFormat('en-CA',{timeZone:'America/Los_Angeles',year:'numeric',month:'2-digit',day:'2-digit'}).format(now);
function createStore(db,now=()=>new Date()){
 db.exec(`CREATE TABLE IF NOT EXISTS case_reports(key TEXT PRIMARY KEY,date TEXT NOT NULL,case_text TEXT NOT NULL,record_text TEXT NOT NULL DEFAULT '',actor TEXT NOT NULL,submitted_by TEXT NOT NULL,submitted_at TEXT NOT NULL);
 CREATE INDEX IF NOT EXISTS case_reports_date ON case_reports(date);`);
 function put(body,user){
  const key=String(body?.id||'').toLowerCase();
  if(!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(key))throw fail('Invalid form id.');
  const caseText=screenText(body.caseText,'case'),recordText=String(body.recordText??'').trim()?screenText(body.recordText,'record'):'',at=now();
  // The phone sends a form again after a lost answer: the same id is the same case.
  const {changes}=db.prepare('INSERT OR IGNORE INTO case_reports VALUES(?,?,?,?,?,?,?)').run(key,today(at),caseText,recordText,String(user.uid),String(user.name||user.email||'').trim().slice(0,160),at.toISOString());
  return changes?{saved:true,key}:{saved:true,key,repeated:true};
 }
 function query({from,to}){
  if(!validDate(from)||!validDate(to)||from>to)throw fail('Invalid date range.');
  return db.prepare('SELECT key,date,case_text AS caseText,record_text AS recordText,submitted_by AS submittedBy,submitted_at AS submittedAt FROM case_reports WHERE date>=? AND date<=? ORDER BY submitted_at DESC').all(from,to);
 }
 return {put,query};
}
function mount(app,{auth=require('./has/server/pbbAuth'),nameOf=()=>''}={}){
 let store;
 const local=()=>store||=createStore(require('./reportSqlite').local().db);
 const handler=fn=>async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{await fn(req,res);}catch(error){
   if(!error.status)console.error('Case report error:',error.message);
   res.status(error.status||500).json({error:error.status?error.message:'The case could not be saved or read. Please try again.'});
  }
 };
 app.post('/case-submissions',handler(async(req,res)=>{
  const user=await auth.authenticate(req).catch(()=>null);
  if(!user?.uid)throw fail('Employee sign-in required.',401);
  if(!auth.isEmployee(user))throw fail('Only employees can use this form.',403);
  res.status(201).json(local().put(req.body,{...user,name:nameOf(user)}));
 }));
 app.get('/case-report',handler((req,res)=>{
  if(!req.desktopUser?.uid)throw fail('Employee sign-in required.',401);
  res.json({rows:local().query({from:String(req.query.from||''),to:String(req.query.to||'')})});
 }));
}
module.exports={createStore,mount};
