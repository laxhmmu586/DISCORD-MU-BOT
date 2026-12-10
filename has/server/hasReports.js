const path=require('node:path'),fs=require('node:fs');
const groups=require('../public/employee-account-groups'),positions=require('../public/employee-positions');
const fail=(message,status=400)=>{throw Object.assign(Error(message),{status});};
const unavailable=()=>fail('Checklists are temporarily unavailable. Please retry later.',503);
const permissionPolicy=require('../public/employee-permissions');
const mainAccount=employee=>Boolean(employee&&(employee.isServerOwner||require('./serverOwners').isOwner(employee.loginId)||!groups.isHeadquarter(employee)));
const canChecklistManage=employee=>mainAccount(employee)&&permissionPolicy.allowed(employee,'checklist.supervisor');
// Monthly HAS reports moved to has-station.com. This service keeps the shared
// workspace context (Admin and Checklist navigation) and the station checklists.
function registerHasReports(app,{employees,profiles,authenticate,reportDb}){
 let db,ownsDatabase=false;
 function database(){
  if(db)return db;
  let candidate,owned=false;
  try{
   const filename=process.env.HAS_REPORT_DB_PATH;
   if(reportDb)candidate=reportDb;
   else if(filename){if(filename!==':memory:')fs.mkdirSync(path.dirname(path.resolve(filename)),{recursive:true});candidate=new (require('better-sqlite3'))(filename);owned=true;}
   else candidate=employees.db;
   candidate.exec('CREATE TABLE IF NOT EXISTS has_reports(scope TEXT NOT NULL,kind TEXT NOT NULL,month TEXT NOT NULL,data TEXT NOT NULL,PRIMARY KEY(scope,kind,month))');
   db=candidate;ownsDatabase=owned;return db;
  }catch(error){if(owned&&candidate?.open)candidate.close();console.error('Checklist database initialization:',error);unavailable();}
 }
 app.use('/has-report-api',async(req,res,next)=>{res.set('Cache-Control','private, no-store');try{req.reportUser={...await authenticate(req),workspaceScope:req.get('X-Workspace-Account')||null};next();}catch{res.status(401).json({error:'Sign in required.'});}});
 const context=user=>{const employee=require('./workspaceScope').scopeEmployee(profiles.linked(user),user.workspaceScope);if(!employee)fail('Link your employee profile first.',403);return {employee,scope:groups.scope(employee),permissions:{}};};
 const key=scope=>JSON.stringify([scope.station,scope.account]);
 const read=(scope,kind,month)=>{const row=database().prepare('SELECT data FROM has_reports WHERE scope=? AND kind=? AND month=?').get(key(scope),kind,month);return row?JSON.parse(row.data):{revision:0,values:{}};};
 const handler=fn=>async(req,res)=>{try{await fn(req,res);}catch(e){const infrastructure=['ENOENT','EACCES','EPERM','ENOTDIR'].includes(e.code)||String(e.code||'').startsWith('SQLITE_');if(infrastructure)console.error('Checklist request:',e);const status=infrastructure?503:e.status||400;if(status===503)res.set('Retry-After','30');res.status(status).json({error:infrastructure?'Checklists are temporarily unavailable. Please retry later.':e.message});}};
 app.get('/has-report-api/context',handler(async(req,res)=>{const {employee,scope,permissions}=context(req.reportUser);res.json({scope,permissions,canChecklist:require('./hasChecklists').allowed(employee),canDashboard:false,canAdmin:['Supervisor','Business Manager'].includes(positions.normalize(employee.position))||require('./employees').ADMIN_EMAILS.has(String(req.reportUser.email||'').trim().toLowerCase())});}));
 require('./hasChecklists').register(app,{context,handler,supervisor:canChecklistManage,database,read,key,employees});
 return {context,close(){if(ownsDatabase&&db?.open)db.close();db=undefined;ownsDatabase=false;}};
}
module.exports={registerHasReports};
