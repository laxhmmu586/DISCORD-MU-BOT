// App Store review account (test@hm.com): read-only, with passenger details masked.
// The account is spotted from the sign-in token's email without checking the signature;
// that is safe because being spotted only takes rights away (no writes, masked data).
const REVIEW_EMAILS=new Set(String(process.env.REVIEW_ACCOUNT_EMAILS||'test@hm.com').split(',').map(v=>v.trim().toLowerCase()).filter(Boolean));
// Writes the review account may still make: signing a device in, push registration, reading notices, picking a workspace.
const ALLOWED_WRITES=[/^\/desktop-device-enroll\/?$/,/^\/notification-api\/device\/?$/,/^\/notification-api\/messages\/read\/?$/,/^\/profile-api\/select-account\/?$/];
// The passenger forms (240, Miss Flight, baggage report) answer as if they were sent. Nothing is
// sent or saved: no case, no email, no Discord message.
const DEMO_FORMS=[
 [/^\/transit-240\/?$/,200,at=>({ok:true,submittedAt:at,discord:{demo:true}})],
 [/^\/contact-form-submissions\/?$/,201,()=>({created:true,discord:{demo:true}})],
 [/^\/(?:refuse|case)-submissions\/?$/,201,()=>({saved:true,demo:true})],
 [/^\/cbs-cases\/?$/,201,at=>({created:true,record:{rowNumber:2,submittedAt:at},emailResults:[],emailError:'',discord:{demo:true},discordError:'',deliveryPending:false,demo:true})],
];
// What Flight Control and Report read. The review account may read these without an approved
// iPhone, which a reviewer cannot get. All of it is JSON or an event stream, so it is masked;
// downloads and other searches still need an approved device.
const DEVICE_FREE=/^\/(?:dashboard-snapshot|flight-sy|sy-live-stream|warning-acknowledgements|flight-telex|cbs-missing-bags|reports\/version|sales-report\/meta|(?:reissue|refuse|case|seat-request|sales-details|vip|psm|inad)-report)\/?$/;
function deviceFree(req,email){
 if(!req.reviewAccount||req.method!=='GET'||!REVIEW_EMAILS.has(String(email||'').trim().toLowerCase()))return false;
 return DEVICE_FREE.test(req.path)||/^\/search\/?$/.test(req.path)&&/^SY(?:\s|\/|$)/i.test(String(req.query?.q||''));
}
// Staff-only data (rosters, memos, own profile): nothing about passengers, left as is.
const STAFF_ONLY=/^\/(?:staff-schedule-api|read-sign-api|profile-api|attendance-api|notification-api|notification-admin-api|workspace)(?:\/|$)/;
// Briefing shows staff by name, so there only passenger-specific fields are masked.
const BRIEFING=/^\/briefing-api(?:\/|$)/;
const PASSENGER_WORDS=new Set(['passenger','passengers','pax','pnr','locator','ticket','tkt','passport','phone','phones','tel','telephone','mobile','cell','email','emails','mail','address','street','zip','postal','birth','dob','nationality','contact','contacts']);
const ALL_WORDS=new Set([...PASSENGER_WORDS,'name','names','surname','firstname','lastname','given','comment','comments','remark','remarks','note','notes','description']);
// Counts and ids are numbers or codes, never personal details.
const SAFE_WORDS=new Set(['count','counts','total','number','no','id','ids','type','status','sent','at','flag','flags','enabled']);
// ...but the number of one of these is the detail itself (ticketNumber, passportNo, phoneNumber).
const NUMBERED=new Set(['ticket','tkt','passport','phone','tel','telephone','mobile','cell','contact']);
// Ticket and EMD numbers, wherever they stand in a text.
const TICKET=/(?<!\d)\d{3}-?\d{10}(?!\d)/g;
const EMAIL=/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi;

function words(key){return String(key).replace(/([a-z0-9])([A-Z])/g,'$1 $2').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);}
// Free text and numbers that belong to one passenger, though the key does not say so.
const PERSONAL_KEYS=/^(?:psmLines|checkinDetails|ffNumber|recordText|ticketText|caseText)$/;
function sensitive(key,set){if(set===ALL_WORDS&&PERSONAL_KEYS.test(key))return true;const w=words(key);if(!w.some(x=>set.has(x)))return false;const last=w[w.length-1];if((last==='number'||last==='no')&&w.some(x=>NUMBERED.has(x)))return true;return !SAFE_WORDS.has(last)||w.length===1;}
function maskText(value){
 if(typeof value!=='string'||!value.trim())return value;
 if(/^[\d\s+()./-]+$/.test(value))return value.replace(/\d(?=[\d\s+()./-]{4})/g,'•');
 return value.split(/(\s+)/).map(part=>/\s/.test(part)||!part?part:part[0]+'•'.repeat(Math.min(Math.max(part.length-1,2),6))).join('');
}
// Airline record dumps (PNR / ticket text) carry passports, birthdays and addresses: hide them whole.
const RECORD_DUMP=/\b(?:PSPT|PAXLST|PASSPORT|FOID|DOCS|PNR RL|CRS RL|ETKT|TKNE|CTCE|CTCM|DEST ADDR|ORIG ADDR|DOB)\b/;
// Passenger names as airlines write them: SURNAME/GIVENMR (a title at the end keeps route codes like LAX/PVG out).
const PAX_NAME=/\b[A-Z][A-Z'-]+\/[A-Z][A-Z'-]*(?:MR|MRS|MS|MSTR|MISS)\b/g;
function scrub(text,set){
 if(typeof text!=='string'||!text)return text;
 if(RECORD_DUMP.test(text))return '[Hidden for the demo account]';
 let out=text.replace(EMAIL,'•••@•••').replace(TICKET,m=>'•••'+m.slice(-4)).replace(PAX_NAME,m=>m[0]+'•••/•••');
 // "Label: value | Label: value" history lines.
 if(out.includes('|'))out=out.split('|').map(piece=>{const at=piece.indexOf(':');if(at<0)return piece;const label=piece.slice(0,at);return sensitive(label,set)?label+': '+maskText(piece.slice(at+1).trim()):piece;}).join('|');
 return out;
}
// A name written SURNAME/GIVEN gets a made-up one, the same each time: with every name masked alike,
// Flight Control took nearly all passengers for duplicate names.
const FULL_NAME=/^\s*[A-Z][A-Z' -]*\/[A-Z][A-Z' -]*$/i;
function alias(value){const plain=value.toUpperCase().replace(/[\s+]+/g,'').split('/').map(part=>part.replace(/(MSTR|MISS|MRS|MR|MS)$/,'')).join('/');const hash=require('crypto').createHmac('sha256',KEY_SECRET).update(plain).digest();return 'DEMO/'+[...hash.subarray(0,7)].map(byte=>String.fromCharCode(65+byte%26)).join('');}
// Stand-ins from etermLog.js (withoutDocuments): already unreadable, and they tell two people apart.
const STAND_IN=/^•••[0-9A-F]{6}$/;
const hideText=value=>STAND_IN.test(value)?value:RECORD_DUMP.test(value)?'[Hidden for the demo account]':FULL_NAME.test(value)?alias(value):maskText(value);
// Keys that only hold a passenger's record or a list of them: their own fields decide what is hidden,
// so codes such as WCHR stay readable.
const HOLDER=new Set(['record','records','row','rows','list','audit','map']);
const holder=(key,value)=>value&&typeof value==='object'&&HOLDER.has(words(key).pop());
// Report rows are identified by a text made of the passenger's name and ticket: keep it unique, not readable.
function rowKey(value){return /[|/]|\d{10}/.test(value)?'demo-'+require('crypto').createHmac('sha256',KEY_SECRET).update(value).digest('hex').slice(0,16).replace(/\d/g,d=>'ghijklmnop'[d]):value;}
const KEY_SECRET=require('crypto').randomBytes(32);
function mask(value,set,inside=false){
 if(Array.isArray(value)){
  // [label, value] pairs, as in case history fields.
  if(value.length===2&&typeof value[0]==='string'&&typeof value[1]==='string'&&sensitive(value[0],set))return [value[0],RECORD_DUMP.test(value[1])?'[Hidden for the demo account]':maskText(value[1])];
  return value.map(item=>mask(item,set,inside));
 }
 if(value&&typeof value==='object'){const out={};for(const [k,v] of Object.entries(value)){const hide=inside||sensitive(k,set)&&!holder(k,v);out[k]=k==='key'&&typeof v==='string'?rowKey(v):typeof v==='string'?(hide?hideText(v):scrub(v,set)):mask(v,set,hide);}return out;}
 if(typeof value==='string')return inside?hideText(value):scrub(value,set);
 return value;
}
function reviewer(req){
 const token=String(req.headers.authorization||'').replace(/^Bearer\s+/i,'');
 const part=token.split('.')[1];if(!part)return false;
 try{const claims=JSON.parse(Buffer.from(part.replace(/-/g,'+').replace(/_/g,'/'),'base64').toString('utf8'));return REVIEW_EMAILS.has(String(claims.email||'').toLowerCase());}catch{return false;}
}
function middleware(req,res,next){
 if(!reviewer(req))return next();
 req.reviewAccount=true;
 res.set('X-MUFC-Review','read-only');
 const form=req.method==='POST'&&DEMO_FORMS.find(([path])=>path.test(req.path));
 if(form){
  // Take in the whole upload first: answering earlier breaks the connection on the phone.
  const answer=()=>res.status(form[1]).json(form[2](new Date().toISOString()));
  if(req.readableEnded||typeof req.resume!=='function')return answer();
  req.once('end',answer);req.resume();return;
 }
 if(!['GET','HEAD','OPTIONS'].includes(req.method)&&!ALLOWED_WRITES.some(re=>re.test(req.path)))
  return res.status(403).json({error:'This is a read-only demo account. Changes are not saved.',code:'review-read-only'});
 if(STAFF_ONLY.test(req.path))return next();
 const set=BRIEFING.test(req.path)?PASSENGER_WORDS:ALL_WORDS;
 const json=res.json.bind(res);res.json=value=>json(mask(value,set));
 const write=res.write.bind(res);
 res.write=(chunk,...rest)=>{
  if(!String(res.getHeader('Content-Type')||'').includes('text/event-stream'))return write(chunk,...rest);
  const text=Buffer.isBuffer(chunk)?chunk.toString('utf8'):String(chunk);
  return write(text.replace(/^data: (.*)$/gm,(line,data)=>{try{return 'data: '+JSON.stringify(mask(JSON.parse(data),set));}catch{return line;}}),...rest);
 };
 next();
}
module.exports={middleware,deviceFree,mask,maskText,reviewer,PASSENGER_WORDS,ALL_WORDS};
