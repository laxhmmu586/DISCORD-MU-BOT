'use strict';
// Seat Request: staff ask for another seat in the app (Home > Request, sign-in only) and Flight Control
// decides in the Windows client (/seat-control, approved computer). Every request, decision, cancel and
// change stays in Report > S-REQ. Only the BN and seats are kept, never the passenger's name.
const fail=(message,status=400)=>Object.assign(Error(message),{status});
const UUID=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const validDate=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&!Number.isNaN(Date.parse(d+'T12:00:00Z'))&&new Date(d+'T12:00:00Z').toISOString().slice(0,10)===d;
const today=now=>new Intl.DateTimeFormat('en-CA',{timeZone:'America/Los_Angeles',year:'numeric',month:'2-digit',day:'2-digit'}).format(now);
const addDays=(date,n)=>new Date(Date.parse(date+'T12:00:00Z')+n*86400000).toISOString().slice(0,10);

// The 777-300ER of all four flights, from LAKE's eTerm SE picture: F6 J52 Y258.
const range=(a,b)=>Array.from({length:b-a+1},(_,i)=>a+i);
const economy=row=>[...'ABCDFGHJKL'].filter(c=>'DFG'.includes(c)||c==='H'?row!==74:'JL'.includes(c)?![31,74].includes(row):'AC'.includes(c)?row!==31:row!==31&&row<=69).join('');
const CABINS=[
 {name:'First Class',rows:[[1,'AL'],[2,'ADHL']]},
 {name:'Business Class',rows:[6,7,8,9,10,11,12,15,16,17,18,19,20].map(row=>[row,'ADHL'])},
 {name:'Economy Class',rows:[...range(31,44),...range(61,74)].map(row=>[row,economy(row)])},
];
const SEATS=new Set(CABINS.flatMap(cabin=>cabin.rows.flatMap(([row,letters])=>[...letters].map(c=>row+c))));
// LAKE, 2027-01-01: everything is closed except these rows. The app draws them; other seats are typed.
const SHOWN=[[6,'ADHL'],[7,'ADHL'],[8,'ADHL'],[31,'DFGH'],[32,'ABCJKL'],[61,'ABCDFGHJKL']];
const DEFAULT_OPEN=new Set(SHOWN.flatMap(([row,letters])=>[...letters].map(c=>row+c)));
const FLIGHTS=['MU586','MU9586','MU578','MU9578']; // one seat map for all four (LAKE)
const TAGS=['','PAY','PLATINUM'];
const seatOf=value=>{const m=String(value??'').toUpperCase().replace(/\s/g,'').match(/^0*(\d{1,3})([A-Z])$/);return m?m[1]+m[2]:'';};

function createStore(db,now=()=>new Date()){
 db.exec(`CREATE TABLE IF NOT EXISTS seat_requests(id TEXT PRIMARY KEY,flight TEXT NOT NULL,date TEXT NOT NULL,bn TEXT NOT NULL,seat_from TEXT NOT NULL,seat_to TEXT NOT NULL,wish TEXT NOT NULL DEFAULT '',tag TEXT NOT NULL DEFAULT '',status TEXT NOT NULL DEFAULT 'pending',seat_final TEXT NOT NULL DEFAULT '',uid TEXT NOT NULL,name TEXT NOT NULL,requested_at TEXT NOT NULL,closed_uid TEXT NOT NULL DEFAULT '',closed_name TEXT NOT NULL DEFAULT '',closed_at TEXT NOT NULL DEFAULT '',replaces TEXT NOT NULL DEFAULT '');
 CREATE INDEX IF NOT EXISTS seat_requests_date ON seat_requests(date,flight);
 CREATE UNIQUE INDEX IF NOT EXISTS seat_requests_waiting ON seat_requests(flight,date,seat_to) WHERE status='pending' AND seat_to<>'';
 CREATE UNIQUE INDEX IF NOT EXISTS seat_requests_bn ON seat_requests(flight,date,bn) WHERE status='pending';
 CREATE TABLE IF NOT EXISTS seat_overrides(flight TEXT NOT NULL,date TEXT NOT NULL,seat TEXT NOT NULL,open INTEGER NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL,PRIMARY KEY(flight,date,seat));`);
 const byId=db.prepare('SELECT * FROM seat_requests WHERE id=?');
 const view=row=>({id:row.id,flight:row.flight,date:row.date,bn:row.bn,from:row.seat_from,to:row.seat_to,wish:row.wish,tag:row.tag,status:row.status,seat:row.seat_final,
  requestedBy:row.name,requestedUid:row.uid,requestedAt:row.requested_at,closedBy:row.closed_name,closedUid:row.closed_uid,closedAt:row.closed_at});
 const nameOf=user=>String(user.name||user.email||'').trim().slice(0,160);
 function flightOf(flight,date){
  flight=String(flight||'').toUpperCase().replace(/^MU0+/,'MU');
  if(!FLIGHTS.includes(flight))throw fail('Seat requests are not set up for this flight.');
  if(!validDate(String(date||'')))throw fail('Invalid flight date.');
  return [flight,date];
 }
 // The seats people were given: the newest approval of each BN.
 const given=(flight,date)=>new Map(db.prepare("SELECT bn,seat_final FROM seat_requests WHERE flight=? AND date=? AND status='approved' ORDER BY closed_at,rowid").all(flight,date).map(row=>[row.bn,row.seat_final]));
 function openSeats(flight,date){
  const open=new Set(DEFAULT_OPEN);
  for(const row of db.prepare('SELECT seat,open FROM seat_overrides WHERE flight=? AND date=?').all(flight,date))row.open?open.add(row.seat):open.delete(row.seat);
  return open;
 }
 const waiting=(flight,date)=>db.prepare("SELECT * FROM seat_requests WHERE flight=? AND date=? AND status='pending' ORDER BY requested_at").all(flight,date);
 const setSeat=(flight,date,seat,open,user)=>db.prepare('INSERT OR REPLACE INTO seat_overrides VALUES(?,?,?,?,?,?)').run(flight,date,seat,open?1:0,String(user.uid),now().toISOString());
 const close=(row,status,user,seat='')=>db.prepare('UPDATE seat_requests SET status=?,seat_final=?,closed_uid=?,closed_name=?,closed_at=? WHERE id=?').run(status,seat,String(user.uid),nameOf(user),now().toISOString(),row.id);
 const settled=row=>fail({approved:'This request is already approved.',rejected:'This request is already rejected.',cancelled:'This request was cancelled.',changed:'This request was changed to another seat.'}[row.status]||'This request is closed.',409);

 const submit=db.transaction((body,user)=>{
  const id=String(body?.id||'').toLowerCase();
  if(!UUID.test(id))throw fail('Invalid request id.');
  const repeated=byId.get(id);
  // The phone sends a request again after a lost answer: the same id is the same request.
  if(repeated){if(repeated.uid!==String(user.uid))throw fail('Invalid request id.');return {...view(repeated),repeated:true};}
  const [flight,date]=flightOf(body.flight,body.date),day=today(now());
  if(date<addDays(day,-1)||date>addDays(day,3))throw fail('This boarding pass is not for a flight of today.');
  const digits=String(body.bn||'').match(/^0*(\d{1,4})$/)?.[1],from=seatOf(body.from),tag=String(body.tag||'').toUpperCase();
  if(!digits||digits==='0')throw fail('Invalid BN.');
  if(!from)throw fail('Invalid current seat.');
  if(!TAGS.includes(tag))throw fail('Choose PAY or Platinum.');
  const bn=digits.padStart(3,'0'),text=String(body.request??'').replace(/[\u0000-\u001f\u007f]+/g,' ').trim();
  if(!text)throw fail('Enter a seat or request.');
  if(text.length>60)throw fail('The request is too long.');
  const to=seatOf(text);
  if(to){
   if(!SEATS.has(to))throw fail('Seat '+to+' does not exist on this aircraft.');
   if(to===from)throw fail('Seat '+to+' is the current seat.');
  }
  if(body.replaces){
   const old=byId.get(String(body.replaces).toLowerCase());
   if(!old||old.uid!==String(user.uid)||old.flight!==flight||old.date!==date||old.bn!==bn)throw fail('The earlier request was not found.',404);
   if(old.status!=='pending')throw settled(old);
   close(old,'changed',user);
  }
  const others=waiting(flight,date),same=others.find(row=>row.bn===bn),taken=to&&others.find(row=>row.seat_to===to);
  if(same)throw fail('BN '+bn+' already has a request waiting, sent by '+same.name+'.',409);
  if(taken)throw fail('Seat '+to+' is already requested.',409);
  if(to&&!openSeats(flight,date).has(to))throw fail('Seat '+to+' is closed and cannot be requested.',409);
  db.prepare('INSERT INTO seat_requests(id,flight,date,bn,seat_from,seat_to,wish,tag,uid,name,requested_at,replaces) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)')
   .run(id,flight,date,bn,from,to,to?'':text,tag,String(user.uid),nameOf(user),now().toISOString(),body.replaces?String(body.replaces).toLowerCase():'');
  return view(byId.get(id));
 });
 const own=(id,user)=>{const row=byId.get(String(id||'').toLowerCase());if(!row||row.uid!==String(user.uid))throw fail('Request not found.',404);return row;};
 const cancel=db.transaction((id,user)=>{
  const row=own(id,user);
  if(row.status==='cancelled')return view(row);
  if(row.status!=='pending')throw settled(row);
  close(row,'cancelled',user);return view(byId.get(row.id));
 });
 const mine=user=>db.prepare('SELECT * FROM seat_requests WHERE uid=? AND date>=? ORDER BY requested_at DESC LIMIT 30').all(String(user.uid),addDays(today(now()),-1)).map(view);
 function seats(flight,date){
  [flight,date]=flightOf(flight,date);
  const requested=waiting(flight,date).filter(row=>row.seat_to);
  return {flight,date,shown:SHOWN,open:[...openSeats(flight,date)],requested:requested.map(row=>({seat:row.seat_to,uid:row.uid,id:row.id}))};
 }
 // Flight Control.
 const pending=()=>db.prepare("SELECT * FROM seat_requests WHERE status='pending' AND date>=? ORDER BY date,requested_at").all(addDays(today(now()),-1)).map(view);
 const control=(flight,date)=>({...seats(flight,date),cabins:CABINS,given:Object.fromEntries([...given(...flightOf(flight,date))].map(([bn,seat])=>[seat,bn]))});
 const decide=db.transaction((body,user)=>{
  const row=byId.get(String(body?.id||'').toLowerCase());
  if(!row)throw fail('Request not found.',404);
  if(!['approve','reject'].includes(body.action))throw fail('Choose Approve or Reject.');
  if(row.status!=='pending')throw settled(row);
  if(body.action==='reject'){close(row,'rejected',user);return view(byId.get(row.id));}
  const seat=seatOf(body.seat||row.seat_to);
  if(!seat)throw fail('Enter the approved seat.');
  if(!SEATS.has(seat))throw fail('Seat '+seat+' does not exist on this aircraft.');
  if(seat===row.seat_from)throw fail('Seat '+seat+' is the current seat.');
  const other=waiting(row.flight,row.date).find(item=>item.seat_to===seat&&item.id!==row.id);
  if(other)throw fail('BN '+other.bn+' is also waiting for seat '+seat+'. Decide that request first.',409);
  const holder=[...given(row.flight,row.date)].find(([bn,held])=>held===seat&&bn!==row.bn);
  if(holder)throw fail('Seat '+seat+' was already given to BN '+holder[0]+'.',409);
  close(row,'approved',user,seat);setSeat(row.flight,row.date,seat,false,user);
  return view(byId.get(row.id));
 });
 const setSeats=db.transaction((body,user)=>{
  const [flight,date]=flightOf(body?.flight,body?.date);
  if(body.action==='reset'){
   db.prepare('DELETE FROM seat_overrides WHERE flight=? AND date=?').run(flight,date);
   for(const seat of given(flight,date).values())if(DEFAULT_OPEN.has(seat))setSeat(flight,date,seat,false,user);
  }else if(body.action==='close-all'){for(const seat of openSeats(flight,date))setSeat(flight,date,seat,false,user);}
  else{
   if(!Array.isArray(body.seats)||!body.seats.length||body.seats.some(seat=>!SEATS.has(seat))||typeof body.open!=='boolean')throw fail('Invalid seats.');
   for(const seat of new Set(body.seats))setSeat(flight,date,seat,body.open,user);
  }
  return control(flight,date);
 });
 function query({from,to}){
  if(!validDate(from)||!validDate(to)||from>to)throw fail('Invalid date range.');
  return db.prepare('SELECT * FROM seat_requests WHERE date>=? AND date<=? ORDER BY requested_at DESC').all(from,to).map(view);
 }
 return {submit:(body,user)=>submit.immediate(body,user),cancel:(id,user)=>cancel.immediate(id,user),decide:(body,user)=>decide.immediate(body,user),setSeats:(body,user)=>setSeats.immediate(body,user),
  mine,item:(id,user)=>view(own(id,user)),seats,pending,control,query,status:(uid,id)=>{const row=byId.get(id);return row?.uid===uid?row:null;}};
}

// Profile photos by sign-in id.
function photosFrom(db){
 const has=name=>db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?").get(name);
 return uid=>{
  const account=has('employee_accounts')&&db.prepare('SELECT employee_id FROM employee_accounts WHERE uid=?').get(uid);
  return account&&has('employee_avatars')&&db.prepare('SELECT data FROM employee_avatars WHERE employee_id=?').get(account.employee_id)?.data
   ||has('external_avatars')&&db.prepare('SELECT data FROM external_avatars WHERE uid=?').get(uid)?.data||'';
 };
}

function mount(app,{auth=require('./has/server/pbbAuth'),nameOf=()=>'',photoOf=()=>'',push}={}){
 let store;
 const local=()=>store||=createStore(require('./reportSqlite').local().db);
 const handler=(fn,signIn)=>async(req,res)=>{
  res.set('Cache-Control','private, no-store');
  try{
   const user=signIn?await auth.authenticate(req).catch(()=>null):req.desktopUser;
   if(!user?.uid)throw fail('Employee sign-in required.',401);
   if(!auth.isEmployee(user))throw fail('Only employees can use this page.',403);
   res.json(await fn(req,{...user,name:nameOf(user)}));
  }catch(error){
   if(!error.status)console.error('Seat request error:',error.message);
   res.status(error.status||500).json({error:error.status?error.message:'The seat request could not be saved or read. Please try again.'});
  }
 };
 // Photos are sent once: the page names the people it already has (known=uid,uid).
 const withPhotos=(req,data,uids)=>{
  if(req.reviewAccount)return {...data,photos:{}};
  const known=new Set(String(req.query.known||'').split(',')),photos={};
  for(const uid of new Set(uids))if(uid&&!known.has(uid))photos[uid]=photoOf(uid)||'';
  return {...data,photos};
 };
 const people=rows=>rows.flatMap(row=>[row.requestedUid,row.closedUid]);

 app.get('/seat-requests',handler(req=>{const data=local().seats(req.query.flight,req.query.date);return withPhotos(req,data,data.requested.map(row=>row.uid));},true));
 app.get('/seat-requests/mine',handler((_req,user)=>({rows:local().mine(user)}),true));
 app.get('/seat-requests/:id',handler((req,user)=>local().item(req.params.id,user),true));
 app.post('/seat-requests',handler((req,user)=>local().submit(req.body,user),true));
 app.post('/seat-requests/:id/cancel',handler((req,user)=>local().cancel(req.params.id,user),true));

 push?.resolvers.set('seat_request',(uid,id)=>{const row=local().status(uid,id);return row&&['approved','rejected'].includes(row.status)?{stage:row.status}:null;});
 const notify=row=>{
  const approved=row.status==='approved';
  push.enqueue('seat_request',row.id,row.status,row.requestedUid,{type:'seat_request',source:'seat_request',requestId:row.id,approvalStage:row.status,
   title:'Seat Request · BN '+row.bn,body:approved?'Seat '+row.seat+' is approved.':(row.to?'Seat '+row.to:'The requested seat')+' is not available.',url:'/app-seat.html'});
  push.flush().catch(()=>console.error('Seat request notification failed'));
 };
 app.get('/seat-control',handler(req=>{
  const rows=local().pending(),data={rows,...(req.query.flight?{map:local().control(req.query.flight,req.query.date)}:{})};
  return withPhotos(req,data,[...people(rows),...(data.map?.requested||[]).map(row=>row.uid)]);
 }));
 app.get('/seat-control/count',handler(()=>({count:local().pending().length})));
 app.post('/seat-control/decide',handler((req,user)=>{
  const row=local().decide(req.body,user);
  if(push)try{notify(row);}catch(error){console.error('Seat request notification:',error.message);}
  return row;
 }));
 app.post('/seat-control/seats',handler((req,user)=>local().setSeats(req.body,user)));
 app.get('/seat-request-report',handler(req=>{const rows=local().query({from:String(req.query.from||''),to:String(req.query.to||'')});return withPhotos(req,{rows},people(rows));}));
}
module.exports={createStore,mount,photosFrom,CABINS,SEATS,DEFAULT_OPEN};
