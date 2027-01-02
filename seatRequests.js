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
// A passenger asks only for seats of the own cabin (LAKE). Flight Control can still offer a seat of another one.
const cabinOf=seat=>CABINS.find(cabin=>cabin.rows.some(([row])=>row===parseInt(seat,10)))?.name;
// LAKE, 2027-01-01: everything is closed except these rows. The app draws them; other seats are typed.
const SHOWN=[[6,'ADHL'],[7,'ADHL'],[8,'ADHL'],[31,'DFGH'],[32,'ABCJKL'],[61,'ABCDFGHJKL']];
const DEFAULT_OPEN=new Set(SHOWN.flatMap(([row,letters])=>[...letters].map(c=>row+c)));
const FLIGHTS=['MU586','MU9586','MU578','MU9578']; // one seat map for all four (LAKE)
const TAGS=['','PAY','PLATINUM'];
// Dragged onto a seat in Seat Control (LAKE). These are closed, for the app and for Flight Control. A locked seat can be
// requested: agents ask for exactly the seats that eTerm keeps locked.
const MARKS={crew:'is a crew seat',broken:'is broken',blocked:'has a red X'},LOCK='lock';
const seatOf=value=>{const m=String(value??'').toUpperCase().replace(/\s/g,'').match(/^0*(\d{1,3})([A-Z])$/);return m?m[1]+m[2]:'';};
// "31DFGH" is four seats of one row in one request, for a party with one boarding pass scanned (LAKE). "31hgfd" is the same.
const groupOf=value=>{const m=String(value??'').toUpperCase().replace(/\s/g,'').match(/^0*(\d{1,3})([A-Z]{1,12})$/);return m?m[1]+[...new Set(m[2])].sort().join(''):'';};
const seatsIn=group=>{const m=String(group||'').match(/^(\d+)([A-Z]+)$/);return m?[...m[2]].map(letter=>m[1]+letter):[];};
const named=group=>(seatsIn(group).length>1?'Seats ':'Seat ')+group;

function createStore(db,now=()=>new Date()){
 db.exec(`CREATE TABLE IF NOT EXISTS seat_requests(id TEXT PRIMARY KEY,flight TEXT NOT NULL,date TEXT NOT NULL,bn TEXT NOT NULL,seat_from TEXT NOT NULL,seat_to TEXT NOT NULL,wish TEXT NOT NULL DEFAULT '',tag TEXT NOT NULL DEFAULT '',status TEXT NOT NULL DEFAULT 'pending',seat_final TEXT NOT NULL DEFAULT '',uid TEXT NOT NULL,name TEXT NOT NULL,requested_at TEXT NOT NULL,closed_uid TEXT NOT NULL DEFAULT '',closed_name TEXT NOT NULL DEFAULT '',closed_at TEXT NOT NULL DEFAULT '',replaces TEXT NOT NULL DEFAULT '');
 CREATE INDEX IF NOT EXISTS seat_requests_date ON seat_requests(date,flight);
 CREATE UNIQUE INDEX IF NOT EXISTS seat_requests_waiting ON seat_requests(flight,date,seat_to) WHERE status='pending' AND seat_to<>'';
 CREATE UNIQUE INDEX IF NOT EXISTS seat_requests_bn ON seat_requests(flight,date,bn) WHERE status='pending';
 CREATE TABLE IF NOT EXISTS seat_overrides(flight TEXT NOT NULL,date TEXT NOT NULL,seat TEXT NOT NULL,open INTEGER NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL,PRIMARY KEY(flight,date,seat));
 CREATE TABLE IF NOT EXISTS seat_crew_default(seat TEXT PRIMARY KEY,actor TEXT NOT NULL,at TEXT NOT NULL);
 CREATE TABLE IF NOT EXISTS seat_marks(flight TEXT NOT NULL,date TEXT NOT NULL,seat TEXT NOT NULL,kind TEXT NOT NULL,actor TEXT NOT NULL,at TEXT NOT NULL,PRIMARY KEY(flight,date,seat));
 CREATE TABLE IF NOT EXISTS seat_offers(id INTEGER PRIMARY KEY,request TEXT NOT NULL,seat TEXT NOT NULL,uid TEXT NOT NULL,name TEXT NOT NULL,at TEXT NOT NULL,state TEXT NOT NULL DEFAULT 'open',answered_at TEXT NOT NULL DEFAULT '');
 CREATE TABLE IF NOT EXISTS seat_terminal(flight TEXT NOT NULL,date TEXT NOT NULL,at TEXT NOT NULL,taken TEXT NOT NULL,locked TEXT NOT NULL,PRIMARY KEY(flight,date));
 CREATE INDEX IF NOT EXISTS seat_offers_request ON seat_offers(request);
 CREATE UNIQUE INDEX IF NOT EXISTS seat_offers_open ON seat_offers(request) WHERE state='open';`);
 const byId=db.prepare('SELECT * FROM seat_requests WHERE id=?');
 // Another seat that Flight Control offered (LAKE): open, accepted, declined or withdrawn. The request itself stays
 // pending while an offer is open, so an app or client that does not know offers still shows it as waiting.
 const lastOffer=db.prepare('SELECT * FROM seat_offers WHERE request=? ORDER BY id DESC LIMIT 1');
 const openOffer=row=>{const offer=row.status==='pending'&&lastOffer.get(row.id);return offer&&offer.state==='open'?offer:null;};
 const endOffer=(row,state)=>db.prepare("UPDATE seat_offers SET state=?,answered_at=? WHERE request=? AND state='open'").run(state,now().toISOString(),row.id);
 const offerView=row=>{const offer=lastOffer.get(row.id);return offer?{offer:offer.seat,offerId:offer.id,offerState:offer.state,offeredBy:offer.name,offeredUid:offer.uid,offeredAt:offer.at,answeredAt:offer.answered_at}:{};};
 const view=row=>({...offerView(row),id:row.id,flight:row.flight,date:row.date,bn:row.bn,from:row.seat_from,to:row.seat_to,wish:row.wish,tag:row.tag,status:row.status,seat:row.seat_final,
  requestedBy:row.name,requestedUid:row.uid,requestedAt:row.requested_at,closedBy:row.closed_name,closedUid:row.closed_uid,closedAt:row.closed_at});
 const nameOf=user=>String(user.name||user.email||'').trim().slice(0,160);
 function flightOf(flight,date){
  flight=String(flight||'').toUpperCase().replace(/^MU0+/,'MU');
  if(!FLIGHTS.includes(flight))throw fail('Seat requests are not set up for this flight.');
  if(!validDate(String(date||'')))throw fail('Invalid flight date.');
  return [flight,date];
 }
 // Seat -> the BN it was given to, from the newest approval of each BN.
 const given=(flight,date)=>new Map([...new Map(db.prepare("SELECT bn,seat_final FROM seat_requests WHERE flight=? AND date=? AND status='approved' ORDER BY closed_at,rowid").all(flight,date).map(row=>[row.bn,row.seat_final]))].flatMap(([bn,group])=>seatsIn(group).map(seat=>[seat,bn])));
 // The seats a waiting request holds: the requested and the offered ones.
 const held=row=>[...new Set([...seatsIn(row.seat_to),...seatsIn(openOffer(row)?.seat)])];
 // Red X, crew and broken are closed; then what Flight Control clicked counts, then a lock, then the default.
 function openSeats(flight,date){
  const open=new Set(DEFAULT_OPEN),marked=marks(flight,date),off=new Set(unlocked(flight,date));
  for(const seat of screen(flight,date).locked)if(!off.has(seat))open.add(seat);
  for(const [seat,kind] of marked)if(kind===LOCK)open.add(seat);
  for(const row of db.prepare('SELECT seat,open FROM seat_overrides WHERE flight=? AND date=?').all(flight,date))row.open?open.add(row.seat):open.delete(row.seat);
  for(const [seat,kind] of marked)if(kind!==LOCK)open.delete(seat);
  return open;
 }
 // The crew seats of every flight (LAKE). What Flight Control did to a seat of this flight, and a seat given to a passenger, go before.
 const crewDefault=()=>db.prepare('SELECT seat FROM seat_crew_default ORDER BY seat').all().map(row=>row.seat);
 const kinds=(flight,date)=>{
  const own=db.prepare('SELECT seat,kind FROM seat_marks WHERE flight=? AND date=?').all(flight,date),skip=new Set([...own.map(row=>row.seat),...given(flight,date).keys()]);
  return [...crewDefault().filter(seat=>!skip.has(seat)).map(seat=>({seat,kind:'crew'})),...own];
 };
 // Checked in or pre-assigned in the newest eTerm seat map (SE), which a Flight Control computer sends. The app refuses
 // these seats, whatever Seat Control says (LAKE).
 const screen=(flight,date)=>{const row=db.prepare('SELECT taken,locked FROM seat_terminal WHERE flight=? AND date=?').get(flight,date);return {taken:JSON.parse(row?.taken||'[]'),locked:JSON.parse(row?.locked||'[]')};};
 const taken=(flight,date)=>new Set(screen(flight,date).taken);
 const terminal=body=>{
  const [flight,date]=flightOf(body?.flight,body?.date);
  if(!/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(body.at)||![body.taken,body.locked].every(list=>Array.isArray(list)&&list.every(seat=>SEATS.has(seat))))throw fail('Invalid seat map.');
  // Computers can have different logs: an older map never takes the place of a newer one.
  db.prepare('INSERT INTO seat_terminal VALUES(?,?,?,?,?) ON CONFLICT(flight,date) DO UPDATE SET at=excluded.at,taken=excluded.taken,locked=excluded.locked WHERE excluded.at>=seat_terminal.at').run(flight,date,body.at,JSON.stringify([...new Set(body.taken)]),JSON.stringify([...new Set(body.locked)]));
  return {ok:true};
 };
 const marks=(flight,date)=>new Map(kinds(flight,date).filter(row=>row.kind!=='none').map(row=>[row.seat,row.kind]));
 // Seats whose lock Flight Control took away. A later eTerm seat map must not bring it back (LAKE).
 const unlocked=(flight,date)=>kinds(flight,date).filter(row=>row.kind==='none').map(row=>row.seat);
 const waiting=(flight,date)=>db.prepare("SELECT * FROM seat_requests WHERE flight=? AND date=? AND status='pending' ORDER BY requested_at").all(flight,date);
 const setSeat=(flight,date,seat,open,user)=>db.prepare('INSERT OR REPLACE INTO seat_overrides VALUES(?,?,?,?,?,?)').run(flight,date,seat,open?1:0,String(user.uid),now().toISOString());
 const unset=(flight,date,seat)=>db.prepare('DELETE FROM seat_overrides WHERE flight=? AND date=? AND seat=?').run(flight,date,seat);
 const close=(row,status,user,seat='')=>db.prepare('UPDATE seat_requests SET status=?,seat_final=?,closed_uid=?,closed_name=?,closed_at=? WHERE id=?').run(status,seat,String(user.uid),nameOf(user),now().toISOString(),row.id);
 const settled=row=>fail({approved:'This request is already approved.',rejected:'This request is already rejected.',cancelled:'This request was cancelled.',changed:'This request was changed to another seat.',declined:'The offered seat was declined.'}[row.status]||'This request is closed.',409);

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
  const bn=digits.padStart(3,'0'),to=groupOf(body.request),wanted=seatsIn(to);
  if(!to)throw fail('Enter a seat number, such as 61F.'); // no other text (LAKE); requests from before that may have words in wish
  for(const seat of wanted){
   if(!SEATS.has(seat))throw fail('Seat '+seat+' does not exist on this aircraft.');
   if(cabinOf(from)&&cabinOf(seat)!==cabinOf(from))throw fail('Seat '+seat+' is in '+cabinOf(seat)+'. Only '+cabinOf(from)+' seats can be requested.');
   if(seat===from)throw fail('Seat '+seat+' is the current seat.');
  }
  if(body.replaces){
   const old=byId.get(String(body.replaces).toLowerCase());
   if(!old||old.uid!==String(user.uid)||old.flight!==flight||old.date!==date||old.bn!==bn)throw fail('The earlier request was not found.',404);
   if(old.status!=='pending')throw settled(old);
   endOffer(old,'declined');close(old,'changed',user);
  }
  const others=waiting(flight,date),same=others.find(row=>row.bn===bn),busy=new Set(others.flatMap(held)),gone=taken(flight,date),open=openSeats(flight,date);
  if(same)throw fail('BN '+bn+' already has a request waiting, sent by '+same.name+'.',409);
  for(const seat of wanted){
   if(busy.has(seat))throw fail('Seat '+seat+' is already requested.',409);
   if(gone.has(seat))throw fail('Seat '+seat+' is already taken.',409);
   if(!open.has(seat))throw fail('Seat '+seat+' is closed and cannot be requested.',409);
  }
  db.prepare('INSERT INTO seat_requests(id,flight,date,bn,seat_from,seat_to,tag,uid,name,requested_at,replaces) VALUES(?,?,?,?,?,?,?,?,?,?,?)')
   .run(id,flight,date,bn,from,to,tag,String(user.uid),nameOf(user),now().toISOString(),body.replaces?String(body.replaces).toLowerCase():'');
  return view(byId.get(id));
 });
 const own=(id,user)=>{const row=byId.get(String(id||'').toLowerCase());if(!row||row.uid!==String(user.uid))throw fail('Request not found.',404);return row;};
 const cancel=db.transaction((id,user)=>{
  const row=own(id,user);
  if(row.status==='cancelled')return view(row);
  if(row.status!=='pending')throw settled(row);
  endOffer(row,'declined');close(row,'cancelled',user);return view(byId.get(row.id));
 });
 // The answer to an offer. Accepting needs no second approval: Flight Control approved the seat by offering it.
 const answer=db.transaction((id,body,user)=>{
  const row=own(id,user),offer=lastOffer.get(row.id),state=body?.accept===true?'accepted':body?.accept===false?'declined':'';
  if(!state)throw fail('Choose Accept or Decline.');
  if(offer&&offer.id===body.offerId&&offer.state===state)return view(row); // sent again after a lost answer
  if(row.status!=='pending')throw settled(row);
  if(!offer||offer.id!==body.offerId||offer.state!=='open')throw fail('This offer is no longer valid.',409);
  endOffer(row,state);
  if(state==='declined')close(row,'declined',user);
  else{const by={uid:offer.uid,name:offer.name};close(row,'approved',by,offer.seat);for(const seat of seatsIn(offer.seat))setSeat(row.flight,row.date,seat,false,by);}
  return view(byId.get(row.id));
 });
 // My Requests in the app: only the flights of today (LAKE). Report > S-REQ keeps every day.
 const mine=user=>db.prepare('SELECT * FROM seat_requests WHERE uid=? AND date=? ORDER BY requested_at DESC LIMIT 30').all(String(user.uid),today(now())).map(view);
 function seats(flight,date){
  [flight,date]=flightOf(flight,date);
  const requested=waiting(flight,date).flatMap(row=>held(row).map(seat=>({seat,uid:row.uid,id:row.id})));
  const gone=taken(flight,date);
  return {flight,date,shown:SHOWN,open:[...openSeats(flight,date)].filter(seat=>!gone.has(seat)),requested};
 }
 // Flight Control.
 const pending=()=>db.prepare("SELECT * FROM seat_requests WHERE status='pending' AND date>=? ORDER BY date,requested_at").all(addDays(today(now()),-1)).map(view);
 const control=(flight,date)=>({...seats(flight,date),open:[...openSeats(...flightOf(flight,date))],crewDefault:crewDefault(),cabins:CABINS,marks:Object.fromEntries(marks(...flightOf(flight,date))),unlocked:unlocked(...flightOf(flight,date)),given:Object.fromEntries(given(...flightOf(flight,date)))});
 const decide=db.transaction((body,user)=>{
  const row=byId.get(String(body?.id||'').toLowerCase());
  if(!row)throw fail('Request not found.',404);
  if(!['approve','reject','offer','withdraw'].includes(body.action))throw fail('Choose Approve, Offer or Reject.');
  if(row.status!=='pending')throw settled(row);
  if(body.action==='withdraw'){endOffer(row,'withdrawn');return view(row);}
  if(body.action==='reject'){endOffer(row,'withdrawn');close(row,'rejected',user);return view(byId.get(row.id));}
  const offering=body.action==='offer',group=groupOf(body.seat||(offering?'':row.seat_to));
  if(!group)throw fail(offering?'Enter the seat to offer.':'Enter the approved seat.');
  if(openOffer(row))throw fail(named(openOffer(row).seat)+(seatsIn(openOffer(row).seat).length>1?' are':' is')+' offered. Withdraw the offer first.',409);
  const marked=marks(row.flight,row.date),others=waiting(row.flight,row.date).filter(item=>item.id!==row.id),gave=given(row.flight,row.date);
  for(const seat of seatsIn(group)){
   if(!SEATS.has(seat))throw fail('Seat '+seat+' does not exist on this aircraft.');
   if(seat===row.seat_from)throw fail('Seat '+seat+' is the current seat.');
   if(MARKS[marked.get(seat)])throw fail('Seat '+seat+' '+MARKS[marked.get(seat)]+'. Remove the mark in Seat Control first.',409);
   const other=others.find(item=>held(item).includes(seat));
   if(other)throw fail('BN '+other.bn+' is also waiting for seat '+seat+'. Decide that request first.',409);
   if(gave.has(seat)&&gave.get(seat)!==row.bn)throw fail('Seat '+seat+' was already given to BN '+gave.get(seat)+'.',409);
  }
  if(offering){
   if(group===row.seat_to)throw fail(seatsIn(group).length>1?'Seats '+group+' are the requested seats. Approve them.':'Seat '+group+' is the requested seat. Approve it.');
   db.prepare('INSERT INTO seat_offers(request,seat,uid,name,at) VALUES(?,?,?,?,?)').run(row.id,group,String(user.uid),nameOf(user),now().toISOString());
   return view(row);
  }
  // Another seat than the one asked for needs the passenger's yes (LAKE). A request in words has no such seat.
  if(row.seat_to&&group!==row.seat_to)throw fail(seatsIn(group).length>1?'Seats '+group+' are not the requested seats. Offer them first.':'Seat '+group+' is not the requested seat. Offer it first.',409);
  close(row,'approved',user,group);
  for(const seat of seatsIn(group))setSeat(row.flight,row.date,seat,false,user);
  return view(byId.get(row.id));
 });
 const setSeats=db.transaction((body,user)=>{
  const [flight,date]=flightOf(body?.flight,body?.date);
  if(body.action==='reset'){
   db.prepare('DELETE FROM seat_overrides WHERE flight=? AND date=?').run(flight,date);
   for(const seat of given(flight,date).keys())setSeat(flight,date,seat,false,user);
  }else if(body.action==='crew-default'){ // the crew seats of this flight become those of every flight
   const crew=[...marks(flight,date)].filter(([,kind])=>kind==='crew').map(([seat])=>seat);
   db.prepare('DELETE FROM seat_crew_default').run();
   for(const seat of crew)db.prepare('INSERT INTO seat_crew_default VALUES(?,?,?)').run(seat,String(user.uid),now().toISOString());
  }else if(body.action==='close-all'){for(const seat of openSeats(flight,date))setSeat(flight,date,seat,false,user);}
  else{
   if(!Array.isArray(body.seats)||!body.seats.length||body.seats.some(seat=>!SEATS.has(seat)))throw fail('Invalid seats.');
   const marked=marks(flight,date);
   if(body.mark!==undefined){
    if(body.mark!==''&&body.mark!==LOCK&&!Object.hasOwn(MARKS,body.mark))throw fail('Invalid mark.');
    const asked=new Map(seats(flight,date).requested.map(item=>[item.seat,item])),gave=given(flight,date);
    for(const seat of new Set(body.seats)){
     if(!body.mark){db.prepare('INSERT OR REPLACE INTO seat_marks VALUES(?,?,?,?,?,?)').run(flight,date,seat,'none',String(user.uid),now().toISOString());if(marked.get(seat)===LOCK&&!gave.has(seat))unset(flight,date,seat);continue;}
     if(asked.has(seat))throw fail('Seat '+seat+' is requested or offered. Decide that request first.',409);
     if(gave.has(seat))throw fail('Seat '+seat+' was already given to a passenger.',409);
     db.prepare('INSERT OR REPLACE INTO seat_marks VALUES(?,?,?,?,?,?)').run(flight,date,seat,body.mark,String(user.uid),now().toISOString());
     if(body.mark===LOCK)unset(flight,date,seat); // a click from before does not keep it closed
    }
    return control(flight,date);
   }
   if(typeof body.open!=='boolean')throw fail('Invalid seats.');
   const held=body.open&&body.seats.find(seat=>MARKS[marked.get(seat)]);
   if(held)throw fail('Seat '+held+' '+MARKS[marked.get(held)]+'. Remove the mark first.',409);
   for(const seat of new Set(body.seats))setSeat(flight,date,seat,body.open,user);
  }
  return control(flight,date);
 });
 function query({from,to}){
  if(!validDate(from)||!validDate(to)||from>to)throw fail('Invalid date range.');
  return db.prepare('SELECT * FROM seat_requests WHERE date>=? AND date<=? ORDER BY requested_at DESC').all(from,to).map(view);
 }
 return {submit:(body,user)=>submit.immediate(body,user),cancel:(id,user)=>cancel.immediate(id,user),answer:(id,body,user)=>answer.immediate(id,body,user),decide:(body,user)=>decide.immediate(body,user),setSeats:(body,user)=>setSeats.immediate(body,user),
  terminal,mine,item:(id,user)=>view(own(id,user)),seats,pending,control,query,
  // What a push may still say: the decision, or the offer that is open now.
  stage:(uid,id)=>{const row=byId.get(id);if(row?.uid!==uid)return null;const offer=openOffer(row);return offer?'offer-'+offer.id:['approved','rejected'].includes(row.status)?row.status:null;}};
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
 const people=rows=>rows.flatMap(row=>[row.requestedUid,row.closedUid,row.offeredUid]);

 app.get('/seat-requests',handler(req=>{const data=local().seats(req.query.flight,req.query.date);return withPhotos(req,data,data.requested.map(row=>row.uid));},true));
 app.get('/seat-requests/mine',handler((_req,user)=>({rows:local().mine(user)}),true));
 app.get('/seat-requests/:id',handler((req,user)=>local().item(req.params.id,user),true));
 app.post('/seat-requests',handler((req,user)=>local().submit(req.body,user),true));
 app.post('/seat-requests/:id/cancel',handler((req,user)=>local().cancel(req.params.id,user),true));

 app.post('/seat-requests/:id/offer',handler((req,user)=>local().answer(req.params.id,req.body,user),true));

 push?.resolvers.set('seat_request',(uid,id)=>{const stage=local().stage(uid,id);return stage?{stage}:null;});
 const notify=row=>{
  const stage=local().stage(row.requestedUid,row.id),approved=row.status==='approved',many=group=>seatsIn(group).length>1,asked=row.to?named(row.to):'The requested seat';
  if(!stage)return; // an offer was withdrawn
  push.enqueue('seat_request',row.id,stage,row.requestedUid,{type:'seat_request',source:'seat_request',requestId:row.id,approvalStage:stage,
   title:'Seat Request · BN '+row.bn,body:approved?named(row.seat)+(many(row.seat)?' are approved.':' is approved.'):row.status==='pending'?'Flight Control offers '+named(row.offer).toLowerCase().split(' ')[0]+' '+row.offer+'.':asked+(many(row.to)?' are not available.':' is not available.'),url:'/app-seat.html'});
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
 app.post('/seat-control/terminal',handler(req=>local().terminal(req.body)));
 app.post('/seat-control/seats',handler((req,user)=>local().setSeats(req.body,user)));
 app.get('/seat-request-report',handler(req=>{const rows=local().query({from:String(req.query.from||''),to:String(req.query.to||'')});return withPhotos(req,{rows},people(rows));}));
}
module.exports={createStore,mount,photosFrom,CABINS,SEATS,DEFAULT_OPEN};
