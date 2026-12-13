'use strict';
// One-time import of the Admin > Contact directory from the MU STAFF Google Sheet into the
// employee database. Safe to run again: it does nothing once the tables hold data.
// Reads only CONTACT!C:F and the CODE employee rows (header row → first fully blank row).
// Prints counts only, never values.
require('dotenv').config();
const path=require('node:path');
const Database=require('better-sqlite3');
const {google}=require('googleapis');
const {createContactDirectory,parseCode,parseContacts}=require('../has/server/contactDirectory');

const SHEET_ID=process.env.CONTACT_DIRECTORY_SHEET_ID||'1ZEgDgtGL0r9BzXITikpHOYEGhx1TsxZNVODKtD0f_cw';
const CODE_GID=Number(process.env.CONTACT_DIRECTORY_CODE_GID||1964783098);
const CONTACT_GID=Number(process.env.CONTACT_DIRECTORY_CONTACT_GID||1323624717);
const filename=process.argv[2]||process.env.PBB_EMPLOYEE_DB_PATH||path.join(__dirname,'..','data','EP.DB');

(async()=>{
 const auth=new google.auth.GoogleAuth({credentials:{client_email:process.env.GOOGLE_CLIENT_EMAIL,private_key:process.env.GOOGLE_PRIVATE_KEY?.replace(/\\n/g,'\n')},scopes:['https://www.googleapis.com/auth/spreadsheets.readonly']});
 const sheets=google.sheets({version:'v4',auth});
 const meta=await sheets.spreadsheets.get({spreadsheetId:SHEET_ID,fields:'sheets.properties(sheetId,title)'});
 const title=gid=>{const sheet=meta.data.sheets.find(s=>s.properties.sheetId===gid);if(!sheet)throw Error('Sheet tab '+gid+' not found');return "'"+sheet.properties.title.replace(/'/g,"''")+"'";};
 const [code,contact]=await Promise.all([
  sheets.spreadsheets.values.get({spreadsheetId:SHEET_ID,range:title(CODE_GID)+'!A:Z'}),
  sheets.spreadsheets.values.get({spreadsheetId:SHEET_ID,range:title(CONTACT_GID)+'!C:F'})
 ]);
 const db=new Database(filename);db.pragma('journal_mode = WAL');db.pragma('busy_timeout = 5000');
 try{
  const result=createContactDirectory({db}).importData({contacts:parseContacts(contact.data.values||[]),codes:parseCode(code.data.values||[])});
  console.log(JSON.stringify(result));
 }finally{db.close();}
})().catch(error=>{console.error('Import failed:',error.message);process.exitCode=1;});
