'use strict';
const Database = require('better-sqlite3');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const types = ['vip', 'psmMsg', 'inad', 'salesDetails'];
// The Daily Sales Report has no flight. The passenger records name the EMD, so its number leads to the flight.
const emdDigits=value=>String(value||'').replace(/\D/g,'');
const joined=values=>values.map(v=>String(v||'').trim().toUpperCase()).join('|');
// One Authorization Report row for each passenger: seat, bags and messages may change during the day.
// An involuntary upgrade has a row of its own, and so has each ASVC detail (its EMD numbers).
function authorizationIdentity(row){
  const type=String(row.type||'').trim().toUpperCase();
  return joined([row.date||row.flightDate,row.flightNo,row.passenger,row.bn,['','PSM','MSG'].includes(type)?'PSM/MSG':type,type==='ASVC SEAT/PDUG'?row.detail:'']);
}
// The EMD numbers in the passenger records of a flight (the SY object of the complete Eterm log).
function paidEmds(sy) {
  const text=JSON.stringify((sy?.bnAudit||[]).map(row=>(row.passengerRecord||row).paidProductsShort||[]));
  return [...new Set([...text.matchAll(/\bEMDA-(\d{13})\b/g)].map(match=>match[1]))];
}
const MONTHS=['JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC'];
const flightDay=value=>{const m=String(value||'').match(/^(\d{2})([A-Z]{3})(\d{2})$/),month=m?MONTHS.indexOf(m[2])+1:0;return month?`20${m[3]}-${String(month).padStart(2,'0')}-${m[1]}`:'';};
class ReportStore {
  constructor(filename) {
    if (filename !== ':memory:') fs.mkdirSync(path.dirname(filename), {recursive:true});
    this.db = new Database(filename, {timeout:5000});
    this.db.pragma('journal_mode = WAL');
    this.db.pragma('synchronous = FULL');
    this.db.exec(`CREATE TABLE IF NOT EXISTS report_meta(key TEXT PRIMARY KEY,value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS report_records(type TEXT NOT NULL,key TEXT NOT NULL,date TEXT NOT NULL,flight TEXT NOT NULL,data TEXT NOT NULL,PRIMARY KEY(type,key));
      CREATE INDEX IF NOT EXISTS report_date ON report_records(type,date,flight);
      CREATE TABLE IF NOT EXISTS report_sources(key TEXT PRIMARY KEY,hash TEXT NOT NULL,checked_at TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS sales_flights(emd TEXT PRIMARY KEY,flight TEXT NOT NULL,date TEXT NOT NULL);
      INSERT OR IGNORE INTO report_meta VALUES('revision','0');`);
    if(!this.db.prepare('PRAGMA table_info(report_records)').all().some(c=>c.name==='identity'))this.db.exec("ALTER TABLE report_records ADD COLUMN identity TEXT NOT NULL DEFAULT ''; CREATE INDEX IF NOT EXISTS report_identity ON report_records(type,identity);");
    this.mergeAuthorization();
  }
  // Once: rows saved before the identity above. The newest of a passenger stays, with the remarks of all;
  // what is replaced goes to report_repair_backup.
  mergeAuthorization() {
    if(this.db.prepare("SELECT 1 FROM report_meta WHERE key='psmMsgMerged'").get())return;
    this.db.transaction(()=>{
      this.db.exec('CREATE TABLE IF NOT EXISTS report_repair_backup(type TEXT,key TEXT,data TEXT,repaired_at TEXT,PRIMARY KEY(type,key))');
      const now=new Date().toISOString(),groups=new Map();
      const backup=this.db.prepare("INSERT OR IGNORE INTO report_repair_backup VALUES('psmMsg',?,?,?)");
      const remove=this.db.prepare("DELETE FROM report_records WHERE type='psmMsg' AND key=?");
      const update=this.db.prepare("UPDATE report_records SET data=?,identity=? WHERE type='psmMsg' AND key=?");
      for(const {key,data} of this.db.prepare("SELECT key,data FROM report_records WHERE type='psmMsg' ORDER BY rowid").all()){
        const row=JSON.parse(data),identity=row.passenger?authorizationIdentity(row):key;
        if(!groups.has(identity))groups.set(identity,[]);
        groups.get(identity).push({key,data,row});
      }
      let removed=0;
      for(const [identity,list] of groups){
        list.sort((a,b)=>String(a.row.recordedAt||'').localeCompare(String(b.row.recordedAt||'')));
        const last=list[list.length-1];
        if(list.length>1){
          for(const item of list)backup.run(item.key,item.data,now);
          for(const item of list.slice(0,-1)){remove.run(item.key);removed++;}
          last.row.remark=[...new Set(list.map(item=>String(item.row.remark||'').trim()).filter(Boolean))].join(' / ');
          // A later screen without bag tags does not take the known ones away.
          last.row.bags=last.row.bags||list.map(item=>item.row.bags).filter(Boolean).pop()||'';
          last.row.recordedAt=list.find(item=>item.row.recordedAt)?.row.recordedAt||last.row.recordedAt;
          last.data=JSON.stringify(last.row);
        }
        update.run(last.data,identity,last.key);
      }
      this.db.prepare("INSERT INTO report_meta VALUES('psmMsgMerged',?)").run(now);
      if(removed)this.bump('psmMsg');
    })();
  }
  ready() { if (!this.db.prepare("SELECT 1 FROM report_meta WHERE key='imported'").get()) throw Error('Report database import has not been verified.'); }
  revision(type) {return this.db.prepare('SELECT value FROM report_meta WHERE key=?').get(type?'revision:'+type:'revision')?.value||'0';}
  bump(type) {
    this.db.prepare("UPDATE report_meta SET value=CAST(value AS INTEGER)+1 WHERE key='revision'").run();
    this.db.prepare("INSERT INTO report_meta VALUES(?, '1') ON CONFLICT(key) DO UPDATE SET value=CAST(value AS INTEGER)+1").run('revision:'+type);
  }
  put(type, rows, {importing=false}={}) {
    if (!types.includes(type)) return {appended:0, updated:0};
    return this.db.transaction(() => {
      let appended=0, updated=0;
      const get=this.db.prepare('SELECT key,data FROM report_records WHERE type=? AND key=?');
      const matching=this.db.prepare('SELECT key,data FROM report_records WHERE type=? AND identity=? LIMIT 2');
      const put=this.db.prepare('INSERT OR REPLACE INTO report_records(type,key,date,flight,data,identity) VALUES(?,?,?,?,?,?)');
      for (const input of rows) {
        if (String(input.key||'').startsWith('__SCAN__') || input.passenger==='__SCAN_COMPLETE__') continue;
        const row={...input};
        let key=String(row.key || [row.flightDate||row.date,row.flightNo,row.passenger].join('|')).trim().toUpperCase();
        const identity=type==='psmMsg'&&row.passenger?authorizationIdentity(row):joined(type==='salesDetails'?[row.date,row.emd,row.type,row.flightNo,row.reportDate]:type==='inad'?[row.date,row.flightNo,row.passenger,row.bn,row.service]:[key]);
        let old=get.get(type,key);
        if(!old&&!importing&&['salesDetails','inad','psmMsg'].includes(type)){const matches=matching.all(type,identity);if(matches.length===1){old=matches[0];key=old.key;row.key=key;}}
        const previous=old?JSON.parse(old.data):null;
        if (previous) {row.recordedAt=previous.recordedAt; if(type==='psmMsg'){row.remark=previous.remark||'';if(!row.bags&&previous.bags)row.bags=previous.bags;}}
        if(type==='salesDetails'&&!row.flightNo)row.flightNo=this.salesFlight(row.emd)||previous?.flightNo||'';
        const data=JSON.stringify(row);
        if (old?.data===data) continue;
        put.run(type,key,row.date||'',row.flightNo||'',data,identity);
        old?updated++:appended++;
      }
      if(appended+updated)this.bump(type);
      return {appended,updated,stored:appended+updated,source:'sqlite'};
    })();
  }
  salesFlight(emd) {return this.db.prepare('SELECT flight FROM sales_flights WHERE emd=?').get(emdDigits(emd))?.flight||'';}
  // EMD numbers seen in the passenger records of one flight. Kept for sales that are reported later;
  // a flight that came with the sale itself is not replaced.
  linkSalesFlight(flight,date,emds) {
    const numbers=[...new Set(emds.map(emdDigits))].filter(emd=>/^\d{13}$/.test(emd));
    if(!flight||!date||!numbers.length)return 0;
    return this.db.transaction(()=>{
      const known=this.db.prepare('INSERT INTO sales_flights VALUES(?,?,?) ON CONFLICT(emd) DO UPDATE SET flight=excluded.flight,date=excluded.date WHERE excluded.date>=sales_flights.date AND (excluded.flight<>sales_flights.flight OR excluded.date<>sales_flights.date)');
      const changed=new Map(numbers.filter(emd=>known.run(emd,flight,date).changes).map(emd=>[emd,true]));
      if(!changed.size)return 0;
      let updated=0;
      const put=this.db.prepare("UPDATE report_records SET flight=?,data=? WHERE type='salesDetails' AND key=?");
      for(const {key,data} of this.db.prepare("SELECT key,data FROM report_records WHERE type='salesDetails' AND flight=''").all()){
        const row=JSON.parse(data);if(!changed.has(emdDigits(row.emd)))continue;
        row.flightNo=flight;put.run(flight,JSON.stringify(row),key);updated++;
      }
      if(updated)this.bump('salesDetails');
      return updated;
    })();
  }
  query(type,{from='',to='',flight=''}={}) {
    this.ready();
    const conditions=['type=?'],args=[type];
    if(from){conditions.push('date>=?');args.push(from);}
    if(to){conditions.push('date<=?');args.push(to);}
    // Sales Details saved before flight numbers were recorded have no flight; keep them when filtering by flight.
    if(flight){conditions.push(type==='salesDetails'?"(flight=? OR flight='')":'flight=?');args.push(flight);}
    return this.db.prepare('SELECT data FROM report_records WHERE '+conditions.join(' AND ')+' ORDER BY date,flight,key').all(...args).map(r=>JSON.parse(r.data));
  }
  remark(key,remark) {
    this.ready();
    return this.db.transaction(()=>{
      const id=String(key).trim().toUpperCase(), old=this.db.prepare("SELECT data FROM report_records WHERE type='psmMsg' AND key=?").get(id);
      if(!old)return {updated:false,notFound:true};
      const row=JSON.parse(old.data); if((row.remark||'')===remark)return {updated:true,remark};
      row.remark=remark;
      this.db.prepare("UPDATE report_records SET data=? WHERE type='psmMsg' AND key=?").run(JSON.stringify(row),id);
      this.bump('psmMsg');
      return {updated:true,remark};
    })();
  }
  sync(key,rows,write) {
    this.ready();
    const hash=crypto.createHash('sha256').update(JSON.stringify(rows)).digest('hex');
    if(this.db.prepare('SELECT hash FROM report_sources WHERE key=?').get(key)?.hash===hash)return {appended:0,updated:0,unchanged:true};
    return this.db.transaction(()=>{const result=write();this.db.prepare('INSERT OR REPLACE INTO report_sources VALUES(?,?,?)').run(key,hash,new Date().toISOString());return result;})();
  }
}
let singleton;
module.exports={ReportStore,types,paidEmds,flightDay,local:()=>singleton ||= new ReportStore(process.env.REPORT_SQLITE_PATH||path.join(__dirname,'data','reports.db'))};
