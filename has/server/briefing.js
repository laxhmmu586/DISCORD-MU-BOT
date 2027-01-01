const crypto=require('node:crypto');
const {allowed,canEdit,colors,externalMu}=require('./staffSchedule');
const {localDate}=require('../../etabAdvisory');
const CONTACTS=[['ATM','310 417 0710'],['LAWA CARROUSEL','310 646 9283*'],['TBIT CUSTOMS CONTROL','310 665 4550*'],['TBIT OPS','310 646 9378'],['DOOR ALRAM','424 646 8565'],['VANDELANDE','310 215 1218'],['CBP SECONDARY','310 568 7530'],['MU OFFICE','310 646 1525\n310 646 1849'],['LAWA ARRC','424 646 5292'],['TBITEC ESCALATORS','310 646 9076'],['LAWA MAINTERNANCE','424 646 9076'],['AIRPORT POLICE','424 646 7911'],['FIRST AID','310 215 6000'],['PARAMADIC','213 485 6180'],['PROSEGURE','310 930 4746'],['MU RESERVATION(LA)','626 583 1500'],['BUSINESS MANAGER','626 889 1216 (LAKE)']].map(([name,phone])=>({name,phone}));
const departureFields=require('../public/briefing-fields');
const scheduledDirections=new Map([['MU583','arrival'],['MU577','arrival'],['MU586','departure'],['MU578','departure']]);
const directionFor=flight=>scheduledDirections.get(flight)||'arrival';
const AUTO=new Set(['registration','eta','gate','pax','crew','std','etd']);
const DEFAULTS={...departureFields.defaults,registration:null,eta:null,gate:null,pax:null,crew:null,aircraftType:'777-300',sta:'0905',rushBags:'',wchrBusiness:'',wchrEconomy:'',wchcBusiness:'',wchcEconomy:'',vip:'',um:'',avih:'',details:'',arrivalLead:'',announcement:'',carousel:'',phoneCall:'',jetBridge:'',finishEverything:'',gShift:'',blockTime:'',firstPax:'',lastPax:'',firstBag:'',lastBag:'',notes:'',instructions:''};
const TIMES=new Set(['blockTime','firstPax','lastPax','firstBag','lastBag']);
const ARRIVAL_DUTIES=new Set(departureFields.arrival);
const COUNTER_SETTINGS=Object.keys(departureFields.defaults).filter(field=>/^counterA\d+(Number|Service)$/.test(field));
const DEPARTURE_SETTINGS=[...COUNTER_SETTINGS,...departureFields.gate.map(([field])=>field+'Label')];
const DUTIES=new Set([...ARRIVAL_DUTIES,...departureFields.counter.map(([field])=>field),...departureFields.gate.map(([field])=>field)]);
// LAKE 2027-01-01: only LAKE (staff-1) and Tamsun (staff-4) may clear a whole briefing. Employee ids, so a changed login keeps the right.
const CLEARERS=new Set(['staff-1','staff-4']);
const fail=(text,status=400)=>{throw Object.assign(Error(text),{status});};
function identity(query){const date=query.date,flight=String(query.flight||'MU583').trim().toUpperCase();if(typeof date!=='string'||!/^20\d{2}-\d{2}-\d{2}$/.test(date)||!Number.isFinite(Date.parse(date))||new Date(date).toISOString().slice(0,10)!==date)fail('Choose a valid date.');if(!/^MU\d{3,4}$/.test(flight))fail('Enter an MU flight number, for example MU583.');const direction=query.direction||directionFor(flight);if(!['arrival','departure'].includes(direction))fail('Choose arrival or departure.');return {date,flight,direction};}
function registerBriefing(app,{employees,profiles,authenticate=require('./pbbAuth').authenticate,etab,booking,chargeLog,expressSendEmail,refreshRoster=async()=>null,buildPdf=require('./briefingPdf').buildBriefingPdf,now=()=>new Date(),clearers=CLEARERS}={}){
 const permissions=require('./pagePermissions').pagePermissions(employees.db,'briefing',()=>employees.get().employees.filter(allowed));
 const db=employees.db,finish=require('./briefingFinish').createFinishStore(db,{now});etab=etab||require('./briefingEtab').createBriefingEtab({db});booking=booking||{read:async()=>({status:'unavailable',fields:{}})};
 db.exec('CREATE TABLE IF NOT EXISTS briefing_records(date TEXT NOT NULL,flight TEXT NOT NULL,data TEXT NOT NULL,updated_at TEXT,updated_by TEXT,PRIMARY KEY(date,flight));CREATE TABLE IF NOT EXISTS briefing_contacts(id INTEGER PRIMARY KEY CHECK(id=1),revision INTEGER NOT NULL,data TEXT NOT NULL);CREATE TABLE IF NOT EXISTS briefing_audit(id INTEGER PRIMARY KEY,date TEXT,flight TEXT,field TEXT NOT NULL,before_value TEXT,after_value TEXT,employee_id TEXT NOT NULL,at TEXT NOT NULL)');
 db.prepare('INSERT OR IGNORE INTO briefing_contacts VALUES(1,0,?)').run(JSON.stringify(CONTACTS));
 db.exec('CREATE TABLE IF NOT EXISTS briefing_reports(id TEXT PRIMARY KEY,date TEXT NOT NULL,flight TEXT NOT NULL,created_at TEXT NOT NULL,created_by TEXT NOT NULL,created_name TEXT NOT NULL,snapshot TEXT NOT NULL,pdf BLOB NOT NULL,sha256 TEXT NOT NULL)');
 if(!db.prepare('PRAGMA table_info(briefing_reports)').all().some(c=>c.name==='deleted_at'))db.exec('ALTER TABLE briefing_reports ADD COLUMN deleted_at TEXT');
 const departureDefaults=require('./briefingDefaults').createDepartureDefaults({db,now,audit:(...args)=>audit(...args)});
 const arrivalDefaults=require('./briefingDefaults').createArrivalDefaults({db,now,audit:(...args)=>audit(...args)});
 const activeAssignments=fields=>{const all=employees.getAll?.().employees||[],ids=new Set(all.filter(row=>row.accountDisabled).map(row=>row.id)),disabled=new Set(all.filter(row=>ids.has(row.id)||ids.has(row.mergedInto)).map(row=>row.name));if(!disabled.size)return fields;for(const field of DUTIES)fields[field]=departureFields.assignmentNames(fields[field]).filter(name=>!disabled.has(name)).join('\n');return fields;};
 const record=({date,flight,direction})=>{
  const row=db.prepare('SELECT * FROM briefing_records WHERE date=? AND flight=?').get(date,flight);
  const {__direction:storedDirection,...stored}=JSON.parse(row?.data||'{}');
  // For scheduled flights, use the schedule to recover records saved with the wrong direction.
  const recordDirection=scheduledDirections.get(flight)||storedDirection;
  direction=direction||recordDirection||directionFor(flight);
  if(recordDirection&&recordDirection!==direction)fail(`This flight's briefing direction is ${recordDirection}.`,409);
  return {date,flight,direction,fields:activeAssignments({...DEFAULTS,...(direction==='departure'?{sta:'',...departureDefaults.values()}:arrivalDefaults.values()),...stored,boardingTime:''}),updatedAt:row?.updated_at||null,revision:db.prepare("SELECT COALESCE(MAX(id),0) AS revision FROM briefing_audit WHERE (date=? AND flight=?) OR field IN ('contacts','departure-defaults','arrival-defaults')").get(date,flight).revision};
 };
 const gateFields=new Set([...departureFields.gateControlTimes.map(([field])=>field),...['F','J','Y','Inf'].map(c=>'gateFinal'+c),...Array.from({length:5},(_,i)=>['gateDelayTime'+(i+1),'gateDelayText'+(i+1)]).flat()]);
 const canEditGateControl=(key,access)=>{if(key.direction!=='departure')return false;if(access.canEditBriefing)return true;if(key.date!==localDate(now()))return false;const employee=employees.get().employees.find(person=>person.id===access.employeeId);if(!employee)return false;const fields=record(key).fields;return ['gateLead','gateAssist'].some(field=>departureFields.assignmentNames(fields[field]).includes(employee.name));};
 const serialize=item=>JSON.stringify({...item.fields,__direction:item.direction});
 db.prepare("UPDATE briefing_records SET data=json_set(data,'$.sta','0905') WHERE COALESCE(json_extract(data,'$.sta'),'')='' AND NOT EXISTS(SELECT 1 FROM briefing_audit WHERE briefing_audit.date=briefing_records.date AND briefing_audit.flight=briefing_records.flight AND field IN ('sta','clear')) AND COALESCE(json_extract(data,'$.__direction'),'arrival')='arrival' AND flight NOT IN ('MU586','MU578')").run();
 db.prepare("UPDATE briefing_records SET data=json_set(data,'$.std','1130') WHERE json_extract(data,'$.std') IS NULL AND (flight IN ('MU586','MU578') OR json_extract(data,'$.__direction')='departure')").run();
 // Restore labels blanked by older Clear operations, while respecting later explicit edits.
 for(const field of COUNTER_SETTINGS)db.prepare("UPDATE briefing_records SET data=json_set(data,?,?) WHERE json_extract(data,?)='' AND NOT EXISTS(SELECT 1 FROM briefing_audit a WHERE a.date=briefing_records.date AND a.flight=briefing_records.flight AND a.field=? AND a.id>COALESCE((SELECT MAX(c.id) FROM briefing_audit c WHERE c.date=a.date AND c.flight=a.flight AND c.field='clear'),0))").run('$.'+field,DEFAULTS[field],'$.'+field,field);
 const contacts=()=>{const row=db.prepare('SELECT * FROM briefing_contacts WHERE id=1').get();return {revision:row.revision,rows:JSON.parse(row.data)};};
 const roster=date=>{if(date!==localDate(now()))return [];const exists=db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='staff_schedule_days'").get();const day=exists?db.prepare('SELECT data FROM staff_schedule_days WHERE date=?').get(date):null,assignments=JSON.parse(day?.data||'{}').assignments||{},avatars=db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='employee_avatars'").get();return employees.get().employees.filter(employee=>allowed(employee)&&assignments[employee.id]&&!['X','VAC','N','CS','CO'].includes(assignments[employee.id].code)).map(({id,name,nickname})=>({id,name,nickname:nickname||'',shift:assignments[id].code,shiftColor:assignments[id].color||colors[assignments[id].code]||'#eeeeee',avatar:avatars?db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?').get(id)?.data||'':''}));};
 const directory=()=>employees.get().employees.filter(allowed).map(({id,name,nickname})=>({id,name,nickname:nickname||'',avatar:db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='employee_avatars'").get()?db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?').get(id)?.data||'':''}));
 const assignedPeople=fields=>{const names=new Set([...DUTIES].flatMap(field=>departureFields.assignmentNames(fields[field]))),avatars=db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='employee_avatars'").get();return employees.get().employees.filter(employee=>allowed(employee)&&names.has(employee.name)).map(({id,name,nickname})=>({id,name,nickname:nickname||'',avatar:avatars?db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?').get(id)?.data||'':''}));};
 const audit=(key,field,before,after,employeeId,at)=>db.prepare('INSERT INTO briefing_audit(date,flight,field,before_value,after_value,employee_id,at) VALUES(?,?,?,?,?,?,?)').run(key?.date||null,key?.flight||null,field,JSON.stringify(before),JSON.stringify(after),employeeId,at);
 const wrap=fn=>async(req,res)=>{try{res.json(await fn(req));}catch(error){res.status(error.status||500).json({error:error.status?error.message:'Briefing could not be loaded or saved. Please retry.'});}};
 // Every @mu.com login may read the briefing sheet, as with the Schedule. One linked to a LAX / MU employee
 // keeps that employee's access; any other is a viewer: it changes nothing and gets no Express passenger list.
 const linkedAllowed=(user,scope)=>{try{return allowed(require('./workspaceScope').scopeOperationsEmployee(profiles.linked(user),scope));}catch{return false;}};
 const isViewer=(user,scope)=>externalMu(user)&&!linkedAllowed(user,scope)&&permissions.allows(user,null,true);
 const viewerAccess={employeeId:'',name:'MU',viewOnly:true,canPreviewEmployee:false,canEditConfig:false,canEditBriefing:false,canEditDepartureDefaults:false,canEditContacts:false,canClear:false};
 app.use('/briefing-api',async(req,res,next)=>{res.set('Cache-Control','private, no-store');let user;try{user=await authenticate(req);}catch{return res.status(401).json({error:'Sign in required.'});}req.briefingUser=user;if(req.path==='/page-permissions')return next();if(isViewer(user,req.get('X-Workspace-Account'))){if(req.method!=='GET')return res.status(403).json({error:'This account can only view the Briefing.'});if(/^\/express(\/|$)/i.test(req.path))return res.status(403).json({error:'This account cannot open the Express list.'});req.briefingAccess={...viewerAccess};return next();}let employee;try{employee=require('./workspaceScope').scopeOperationsEmployee(profiles.linked(user),req.get('X-Workspace-Account'));}catch(error){return res.status(error.status||403).json({error:error.message});}if(!allowed(employee))return res.status(403).json({error:'Briefing requires a linked LAX / MU employee account. DEMO HAS, HAS OPS RAMP, and Headquarter accounts are excluded.'});if(!permissions.allows(user,employee,true))return res.status(403).json({error:'Briefing page access denied.'});const manager=canEdit(user,employee),manage=require('../public/employee-permissions').allowed(employee,'briefing.edit')&&req.query.view!=='employee';req.briefingAccess={employeeId:employee.id,name:employee.nickname||employee.name,canPreviewEmployee:manager,canEditConfig:require('../public/employee-permissions').allowed(employee,'briefing.config')&&req.query.view!=='employee',canEditBriefing:manage,canEditDepartureDefaults:manage&&require('../public/employee-permissions').defaultAllowed(employee,'briefing.edit'),canEditContacts:manage,canClear:manage&&clearers.has(employee.id)};next();});
 require('./departureChecklists').registerDepartureChecklists(app,{db,audit,now,wrap});
 const chargeForm=require('./chargeForm').createChargeForm({db,now,...(chargeLog?{getLog:chargeLog}:{})});
 permissions.register(app,'/briefing-api/page-permissions',req=>req.briefingUser);
 const chargeScope=req=>{
  if(req.query.date===undefined&&req.query.flight===undefined)return null;
  if(!req.query.flight)fail('Choose a departure flight.');
  return identity({...req.query,direction:'departure'});
 };
 const chargeBooking=async key=>{
  // The manual booking is already persisted by Departure autosave. Read it
  // after the SY fallback resolves so a concurrent manual update takes priority.
  const source=await booking.read(key.date,key.flight);
  const manual=record(key).fields.bookingJ;
  return manual!==''&&manual!=null?manual:source?.fields?.bookingJ;
 };
 app.get('/briefing-api/charge-form',wrap(async req=>{
  const key=chargeScope(req),canEdit=req.briefingAccess.canEditDepartureDefaults;
  const pax=key?await chargeBooking(key):null;
  const saved=chargeForm.read(),exchange=chargeForm.readExchange();
  return {...(key?chargeForm.quote(saved,pax,canEdit):{...saved,canEdit}),exchange};
 }));
 app.get('/briefing-api/charge-form/exchange',wrap(()=>chargeForm.exchange()));
 app.post('/briefing-api/charge-form/exchange',wrap(req=>chargeForm.saveExchange(req.body||{},req.briefingAccess)));
 app.post('/briefing-api/charge-form',wrap(async req=>{
  const access=req.briefingAccess;
  if(!access.canEditDepartureDefaults)fail('Only Lead and above can manage Charge Form prices.',403);
  const key=chargeScope(req),pax=key?await chargeBooking(key):null;
  const saved=chargeForm.save(req.body||{},access);
  return key?chargeForm.quote(saved,pax,true):saved;
 }));
 app.get('/briefing-api/departure-defaults',wrap(req=>{if(!req.briefingAccess.canEditDepartureDefaults)fail('Only Lead and above can manage departure defaults.',403);return departureDefaults.read(req.query.section);}));
 app.post('/briefing-api/departure-defaults',wrap(req=>{if(!req.briefingAccess.canEditDepartureDefaults)fail('Only Lead and above can manage departure defaults.',403);return departureDefaults.save(req.body||{},req.briefingAccess);}));
 app.get('/briefing-api/arrival-defaults',wrap(req=>{if(!req.briefingAccess.canEditDepartureDefaults)fail('Only Lead and above can manage arrival defaults.',403);return arrivalDefaults.read(req.query.section);}));
 app.post('/briefing-api/arrival-defaults',wrap(req=>{if(!req.briefingAccess.canEditDepartureDefaults)fail('Only Lead and above can manage arrival defaults.',403);return arrivalDefaults.save(req.body||{},req.briefingAccess);}));
 const etabSource=async(key,item=record(key))=>{const source=await etab.read(key.date,key.flight);if(item.direction!=='departure')return source;const arrivalFlight=source.arrivalFlight||({'MU586':'MU583','MU578':'MU577'}[key.flight]);if(!arrivalFlight)return source;const arrival=record({date:key.date,flight:arrivalFlight,direction:'arrival'}),arrivalSource=await etab.read(key.date,arrivalFlight),registration=arrival.fields.registration??arrivalSource.registration??source.registration??'';return {...source,registration,...(registration&&source.status!=='available'?{status:'available',receivedAt:arrivalSource.receivedAt||arrival.updatedAt||now().toISOString()}:{} )};};
 const defaultDirection=access=>{const duty=roster(localDate(now())).find(p=>p.id===access.employeeId)?.shift;return duty&&duty!=='A'?'departure':'arrival';};
 const quickPermissions=access=>{const date=localDate(now());return {arrival:access.canEditBriefing||roster(date).some(p=>p.id===access.employeeId&&p.shift==='A'),gate:canEditGateControl({date,flight:'MU586',direction:'departure'},access)};};
 const expressConnections=require('./expressConnections').registerExpress(app,{db,etab,now,identity,audit,canEdit:(req,key)=>req.briefingAccess.canEditBriefing||key.date===localDate(now())&&quickPermissions(req.briefingAccess).arrival,sendEmail:expressSendEmail||(message=>require('../../googleDrive').sendExpressConnectionEmail(message))});
 app.get('/briefing-api/quick-tasks',wrap(req=>{const date=localDate(now()),permissions=quickPermissions(req.briefingAccess),tasks=[];for(const [id,label,flight,direction] of [['arrival','Arrival Time Record','MU583','arrival'],['gate','Gate Lead Control Sheet','MU586','departure']]){const key={date,flight,direction};if(permissions[id]&&!['pending','processing','completed'].includes(finish.view(key).state))tasks.push({id,label,...key});}return {date,tasks};}));
 const snapshot=async req=>{
  const direction=defaultDirection(req.briefingAccess);
  const query=req.query.useDefaultDirection==='1'&&req.query.direction!==direction
   ? {...req.query,direction,flight:direction==='departure'?'MU586':'MU583'}
   : req.query;
  const key=identity(query),item=record(key);
  // The live feed supplies flight sources after the form is ready.
  const [flightSource,bookingSource]=req.query.deferFlightSources==='1'?[null,null]:await Promise.all([
   etabSource(key,item),
   item.direction==='departure'?booking.read(key.date,key.flight):null
  ]);
  return {...item,quickPermissions:quickPermissions(req.briefingAccess),defaultDirection:direction,finish:finish.view(key),canEditGateControl:canEditGateControl(key,req.briefingAccess),assignedPeople:assignedPeople(item.fields),etab:flightSource,booking:bookingSource,contacts:contacts(),viewOnly:Boolean(req.briefingAccess.viewOnly),canEditContacts:req.briefingAccess.canEditContacts,canClear:req.briefingAccess.canClear,canEditBriefing:req.briefingAccess.canEditBriefing,canEditDepartureDefaults:req.briefingAccess.canEditDepartureDefaults,canEditConfig:req.briefingAccess.canEditConfig,canPreviewEmployee:req.briefingAccess.canPreviewEmployee,reportsRevision:db.prepare('SELECT id,deleted_at FROM briefing_reports WHERE date=? AND flight=?').all(key.date,key.flight)};};
 db.exec('CREATE TABLE IF NOT EXISTS briefing_reference(id INTEGER PRIMARY KEY CHECK(id=1),revision INTEGER NOT NULL,data TEXT NOT NULL)');
 db.prepare('INSERT OR IGNORE INTO briefing_reference(id,revision,data) VALUES(1,0,?)').run('{}');
 if(!db.prepare('PRAGMA table_info(briefing_reference)').all().some(c=>c.name==='boxes'))db.exec("ALTER TABLE briefing_reference ADD COLUMN boxes TEXT NOT NULL DEFAULT '{}'");
 const reference=()=>{const row=db.prepare('SELECT * FROM briefing_reference WHERE id=1').get();return {revision:row.revision,values:JSON.parse(row.data),boxes:JSON.parse(row.boxes||'{}')};};
 app.get('/briefing-api/reference',wrap(req=>({...reference(),canEdit:req.briefingAccess.canEditBriefing})));
 app.post('/briefing-api/reference',wrap(req=>{if(!req.briefingAccess.canEditBriefing)fail('Only Lead and above can edit reference information.',403);const {revision,values,boxes}=req.body||{};if(!values||Array.isArray(values)||typeof values!=='object'||Object.keys(values).length>1000||Object.entries(values).some(([key,value])=>!/^(membership|important|price|lostfound)[.][a-zA-Z0-9_.-]{1,100}$/.test(key)||typeof value!=='string'||value.length>1500))fail('Invalid reference information.');if(boxes!==undefined&&(!boxes||Array.isArray(boxes)||typeof boxes!=='object'||Object.entries(boxes).some(([key,list])=>!['important','price'].includes(key)||!Array.isArray(list)||list.length>50||list.some(card=>!card||!/^card-[a-zA-Z0-9-]+$/.test(card.id||'')||typeof card.title!=='string'||card.title.length>150||typeof card.text!=='string'||card.text.length>5000))))fail('Invalid reference cards.');return db.transaction(()=>{const before=reference();if(revision!==before.revision)fail('Reference information changed. Reload before saving.',409);db.prepare('UPDATE briefing_reference SET revision=revision+1,data=?,boxes=? WHERE id=1').run(JSON.stringify(values),JSON.stringify(boxes??before.boxes));audit(null,'reference',{values:before.values,boxes:before.boxes},{values,boxes:boxes??before.boxes},req.briefingAccess.employeeId,now().toISOString());return {...reference(),canEdit:true};})();}));
 app.get('/briefing-api',wrap(snapshot));
 app.get('/briefing-api/updates',wrap(snapshot));
 app.get('/briefing-api/stream',(req,res)=>{
  try{identity(req.query);}catch(error){return res.status(400).json({error:error.message});}
  res.set({'Content-Type':'text/event-stream','Cache-Control':'private, no-cache, no-transform','Connection':'keep-alive','X-Accel-Buffering':'no'});res.flushHeaders();let busy=false,last='',closed=false;
  const send=async()=>{if(busy||closed)return;busy=true;try{const viewer=Boolean(req.briefingAccess.viewOnly),employee=viewer?null:require('./workspaceScope').scopeOperationsEmployee(profiles.linked(req.briefingUser),req.get('X-Workspace-Account'));if(viewer?!isViewer(req.briefingUser,req.get('X-Workspace-Account')):!allowed(employee)||!permissions.allows(req.briefingUser,employee,true)||employee.position!==initialPosition){res.end();return;}const state=await snapshot(req),signature=JSON.stringify(state);if(closed)return;if(signature!==last){last=signature;res.write('event: revision\ndata: '+signature+'\n\n');}else res.write(': heartbeat\n\n');}catch{res.end();}finally{busy=false;}};
  const initialPosition=req.briefingAccess.viewOnly?'':profiles.linked(req.briefingUser).position,interval=setInterval(()=>void send(),1000);interval.unref?.();req.on('close',()=>{closed=true;clearInterval(interval);});void send();
 });
 app.get('/briefing-api/roster',wrap(async req=>{if(!req.briefingAccess.canEditBriefing)fail('The working roster is available in manager view only.',403);const {date}=identity(req.query);await refreshRoster();return {date,employees:roster(date),directory:directory()};}));
 const reportView=row=>({id:row.id,date:row.date,flight:row.flight,generatedAt:row.created_at,generatedBy:row.created_name,sha256:row.sha256,direction:row.direction||JSON.parse(row.snapshot||'{}').direction||directionFor(row.flight),filename:`${row.date} ${row.flight} ${(row.direction||JSON.parse(row.snapshot||'{}').direction||directionFor(row.flight)).toUpperCase()} BRIEFING SHEET.pdf`});
 app.get('/briefing-api/reports',wrap(req=>{const key=identity(req.query);return {reports:db.prepare('SELECT id,date,flight,created_at,created_name,sha256,snapshot FROM briefing_reports WHERE date=? AND flight=? AND deleted_at IS NULL ORDER BY created_at DESC,rowid DESC').all(key.date,key.flight).map(reportView)};}));
 async function reportSnapshot(key,access,expected,reportId){
  const current=record(key),source=await etabSource(key,current),bookingSource=current.direction==='departure'?await booking.read(key.date,key.flight):null;if(!expected||Object.keys(DEFAULTS).some(field=>expected[field]!==current.fields[field]))fail('The briefing changed. Reload before generating a report.',409);
  const id=reportId||crypto.randomUUID(),generatedAt=now().toISOString(),snapshot={id,...key,direction:current.direction,generatedAt,generatedBy:access.name,assignmentLabels:Object.fromEntries([...DUTIES].map(field=>{return [field,departureFields.assignmentNames(current.fields[field]).map(name=>{const matches=employees.get().employees.filter(employee=>allowed(employee)&&employee.name===name);return matches.length===1?(matches[0].nickname||matches[0].name):name;}).join(' / ')];})),fields:Object.fromEntries(Object.entries(current.fields).filter(([field])=>field!=='instructions').map(([field,value])=>[field,/^booking[FJY]$/.test(field)&&!value?(bookingSource?.fields?.[field]||''):AUTO.has(field)&&value===null?(source.status==='available'?source[field]||'':''):value])),etab:source.status==='available'?source:null,updatedAt:current.updatedAt};
  if(current.direction==='departure'){snapshot.fields.boardingTime=departureFields.boardingTime(snapshot.fields.etd);snapshot.chargeQuote=chargeForm.quote(chargeForm.read(),await chargeBooking(key),false);}
  return snapshot;
 }
 async function generateReport(key,access,expected,reportId){
  const snapshot=await reportSnapshot(key,access,expected,reportId),{id,generatedAt,direction}=snapshot;
  const bytes=await buildPdf(snapshot);if(!Buffer.isBuffer(bytes)||bytes.subarray(0,5).toString()!=='%PDF-')fail('Report could not be generated.',500);const sha256=crypto.createHash('sha256').update(bytes).digest('hex');
  db.transaction(()=>{db.prepare('INSERT INTO briefing_reports(id,date,flight,created_at,created_by,created_name,snapshot,pdf,sha256) VALUES(?,?,?,?,?,?,?,?,?)').run(id,key.date,key.flight,generatedAt,access.employeeId,access.name,JSON.stringify(snapshot),bytes,sha256);audit(key,'report',null,{id,sha256},access.employeeId,generatedAt);})();return reportView({id,date:key.date,flight:key.flight,created_at:generatedAt,created_name:access.name,sha256,direction});
 }
 app.post('/briefing-api/finish',wrap(req=>{const key=identity(req.body||{}),item=record(key);if(key.direction==='departure'&&!canEditGateControl(key,req.briefingAccess))fail('Only assigned Gate Lead, Gate Assist, or Lead and above can finish Gate Lead.',403);if(!req.body.expected||Object.keys(DEFAULTS).some(field=>req.body.expected[field]!==item.fields[field]))fail('The briefing changed. Reload before Finish.',409);return {finish:finish.schedule(key,item.fields)};}));
 app.post('/briefing-api/finish/cancel',wrap(req=>{const key=identity(req.body||{}),pending=finish.get(key);if(pending&&pending.direction!==key.direction)fail('Choose the correct briefing direction.',409);if((pending?.direction||key.direction)==='departure'&&!canEditGateControl(key,req.briefingAccess))fail('Only Lead and above can cancel Gate Lead.',403);return {finish:finish.cancel(key)};}));
 app.get('/briefing-api/employee-sheet',wrap(async req=>{const key=identity(req.query);const data=await reportSnapshot(key,req.briefingAccess,record(key).fields),saved=reference();return {html:require('./briefingEmployeeSheet').renderEmployeeSheet({...data,priceReference:saved,membershipReference:saved},{membershipCards:req.query.membershipUi===require('../public/briefing-membership').uiVersion})};}));
 app.get('/briefing-api/photo',async(req,res)=>{try{const key=identity(req.query),data=await reportSnapshot(key,req.briefingAccess,record(key).fields);res.set('Content-Disposition',`attachment; filename="${key.date} ${key.flight} ${key.direction.toUpperCase()} BRIEFING.png"`).type('image/png').send(await require('./briefingImage').buildBriefingImage({...data,...(key.direction==='departure'?{priceReference:reference(),membershipReference:reference()}:{})},{photo:true}));}catch(error){res.status(error.status||500).json({error:error.status?error.message:'Briefing image could not be generated.'});}});
 app.get('/briefing-api/control-preview',async(req,res)=>{try{const key=identity(req.query);if(key.direction!=='departure')fail('Choose departure.');const data=await reportSnapshot(key,req.briefingAccess,record(key).fields);res.type('image/png').send(await require('./briefingImage').buildBriefingImage({...data,preview:true}));}catch(error){res.status(error.status||500).json({error:error.status?error.message:'Preview could not be generated.'});}});
 app.post('/briefing-api/reports',wrap(req=>{if(!req.briefingAccess.canEditBriefing)fail('Only Lead and above can generate a report.',403);return generateReport(identity(req.body||{}),req.briefingAccess,req.body.expected);}));
 app.post('/briefing-api/reports/:id/delete',wrap(req=>{if(!req.briefingAccess.canEditBriefing)fail('Only Lead and above can delete reports.',403);const row=db.prepare('SELECT * FROM briefing_reports WHERE id=? AND deleted_at IS NULL').get(req.params.id);if(!row)fail('Report not found.',404);db.transaction(()=>{db.prepare('UPDATE briefing_reports SET deleted_at=?,pdf=?,snapshot=? WHERE id=?').run(now().toISOString(),Buffer.alloc(0),'{}',row.id);audit(row,'report-delete',{id:row.id},null,req.briefingAccess.employeeId,now().toISOString());})();return {deleted:true};}));
 app.get('/briefing-api/reports/:id/pdf',(req,res)=>{const row=db.prepare('SELECT pdf,id,date,flight,snapshot FROM briefing_reports WHERE id=? AND deleted_at IS NULL').get(req.params.id);if(!row)return res.status(404).json({error:'Report not found.'});res.set('Content-Disposition',`inline; filename="${row.date} ${row.flight} ${reportView(row).direction.toUpperCase()} BRIEFING SHEET.pdf"`).type('application/pdf').send(row.pdf);});
 app.get('/briefing-api/reports/:id/preview',(req,res)=>{const row=db.prepare('SELECT snapshot FROM briefing_reports WHERE id=? AND deleted_at IS NULL').get(req.params.id);if(!row)return res.status(404).json({error:'Report not found.'});res.set('Content-Security-Policy',"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'").type('text/html').send(require('./briefingPdf').renderBriefingReport(JSON.parse(row.snapshot)));});
 const save=db.transaction((body,access)=>{
  const key=identity(body),field=body.field;if(!Object.hasOwn(DEFAULTS,field))fail('Unknown briefing field.');let value=body.value;
  if(field==='boardingTime')fail('Boarding Time is calculated from ETD minus 45 minutes.');
  if(body.employeeId!==undefined){if(!DUTIES.has(field))fail('Employees can only be assigned to duty positions.');const employee=directory().find(employee=>employee.id===body.employeeId);if(!employee)fail('This employee is not on the working roster for this date.',409);value=employee.name;}
  if(/^config[FJY]$/.test(field)&&!access.canEditConfig)fail('Only Manager and above can edit Config.',403);
  if(field==='notes'&&key.direction!=='arrival')fail('Notes are available for Arrival only.');
  if(!access.canEditBriefing&&!TIMES.has(field)&&field!=='notes'&&!(gateFields.has(field)&&canEditGateControl(key,access)))fail('Employee view can edit Time Record and Arrival Notes only.',403);
  if(DUTIES.has(field)&&value&&body.employeeId===undefined)fail('Select an employee from the suggestions.');
  if(!(AUTO.has(field)&&value===null)&&(typeof value!=='string'||value.length>(['details','instructions','notes'].includes(field)?5000:DUTIES.has(field)?1500:150)))fail('Invalid field value.');
  const current=record(key);if(body.previous!==current.fields[field])fail('This field was changed by another employee. Reload before editing it.',409);
  const at=now().toISOString();if(current.fields[field]!==value){if(TIMES.has(field)&&db.prepare("SELECT 1 FROM sqlite_master WHERE name='briefing_auto_clock'").get())db.prepare('DELETE FROM briefing_auto_clock WHERE date=? AND flight=?').run(key.date,key.flight);audit(key,field,current.fields[field],value,access.employeeId,at);current.fields[field]=value;db.prepare('INSERT INTO briefing_records VALUES(?,?,?,?,?) ON CONFLICT(date,flight) DO UPDATE SET data=excluded.data,updated_at=excluded.updated_at,updated_by=excluded.updated_by').run(key.date,key.flight,serialize(current),at,access.employeeId);}return record(key);
 });
 app.post('/briefing-api',wrap(req=>save(req.body||{},req.briefingAccess)));
 const assign=db.transaction((body,access)=>{
  if(!access.canEditBriefing)fail('Only Lead and above can change assignments.',403);
  const key=identity(body),from=body.fromField,to=body.toField;if((from!==null&&!DUTIES.has(from))||(to!==null&&!DUTIES.has(to))||(!from&&!to))fail('Choose a valid duty position.');
  const current=record(key);if(from&&body.fromValue!==current.fields[from]||to&&body.toValue!==current.fields[to])fail('This assignment changed. Reload before moving it.',409);
  const source=from?departureFields.assignmentNames(current.fields[from]):[],person=directory().find(person=>person.id===body.employeeId),value=person?.name||(source.length===1?source[0]:null);
  if(!value||from&&!source.includes(value))fail('This employee is not available for assignment.',409);
  if(from===to)return current;const target=to?departureFields.assignmentNames(current.fields[to]):[];
  if(to&&!ARRIVAL_DUTIES.has(to)&&!target.includes(value)&&target.length>=10)fail('This duty already has ten employees.');
  const changes={...(from?{[from]:source.filter(name=>name!==value).join('\n')}:{}),...(to?{[to]:ARRIVAL_DUTIES.has(to)?value:[...new Set([...target,value])].join('\n')}:{})},at=now().toISOString();
  for(const [field,value] of Object.entries(changes)){audit(key,field,current.fields[field],value,access.employeeId,at);current.fields[field]=value;}
  db.prepare('INSERT INTO briefing_records VALUES(?,?,?,?,?) ON CONFLICT(date,flight) DO UPDATE SET data=excluded.data,updated_at=excluded.updated_at,updated_by=excluded.updated_by').run(key.date,key.flight,serialize(current),at,access.employeeId);return record(key);
 });
 app.post('/briefing-api/assign',wrap(req=>assign(req.body||{},req.briefingAccess)));
 const clear=db.transaction((body,access)=>{
  if(!access.canClear)fail('Only LAKE and Tamsun can clear a briefing.',403);
  const key=identity(body),current=record(key);if(!body.expected||Object.keys(DEFAULTS).some(field=>body.expected[field]!==current.fields[field]))fail('This briefing changed. Reload before clearing it.',409);
  const at=now().toISOString(),fields=Object.fromEntries(Object.keys(DEFAULTS).map(field=>[field,COUNTER_SETTINGS.includes(field)||current.direction==='arrival'&&departureFields.arrival.some(key=>field===key+'Label')||current.direction==='departure'&&DEPARTURE_SETTINGS.includes(field)||/^config[FJY]$/.test(field)&&!access.canEditConfig?current.fields[field]:'']));
  const pending=finish.get(key);if(pending?.state==='pending')finish.cancel(key);
  audit(key,'clear',current.fields,fields,access.employeeId,at);if(db.prepare("SELECT 1 FROM sqlite_master WHERE name='briefing_auto_clock'").get())db.prepare('DELETE FROM briefing_auto_clock WHERE date=? AND flight=?').run(key.date,key.flight);
  db.prepare('INSERT INTO briefing_records VALUES(?,?,?,?,?) ON CONFLICT(date,flight) DO UPDATE SET data=excluded.data,updated_at=excluded.updated_at,updated_by=excluded.updated_by').run(key.date,key.flight,serialize({...current,fields}),at,access.employeeId);return record(key);
 });
 app.post('/briefing-api/clear',wrap(req=>clear(req.body||{},req.briefingAccess)));
 const saveContacts=db.transaction((body,access)=>{
  if(!access.canEditContacts)fail('Only Lead and above can edit contact information.',403);
  const current=contacts();if(body.revision!==current.revision)fail('Contact information changed. Reload before saving.',409);
  if(!Array.isArray(body.rows)||body.rows.length!==CONTACTS.length||body.rows.some((row,i)=>row?.name!==CONTACTS[i].name||typeof row.phone!=='string'||row.phone.length>150))fail('Invalid contact information.');
  const rows=body.rows.map(({name,phone})=>({name,phone:phone.trim()}));audit(null,'contacts',current.rows,rows,access.employeeId,now().toISOString());db.prepare('UPDATE briefing_contacts SET revision=revision+1,data=? WHERE id=1').run(JSON.stringify(rows));return contacts();
 });
 app.post('/briefing-api/contacts',wrap(req=>saveContacts(req.body||{},req.briefingAccess)));
 return {generateReport,record,finish,expressConnections};
}
module.exports={registerBriefing,CONTACTS,DEFAULTS,identity};
