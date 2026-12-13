const test=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'..','index.html'),'utf8');
const start=html.indexOf('function billingCsvCell(');
const end=html.indexOf('function billingExportPaymentDrafts(',start);
assert.ok(start>=0&&end>start);
const {billingCsvCell,billingPaymentDraftCsv}=new Function(html.slice(start,end)+'return {billingCsvCell,billingPaymentDraftCsv};')();
test('CSV quotes and embedded commas are escaped',()=>{
 assert.equal(billingCsvCell('Smith, "Jane"'),'"Smith, ""Jane"""');
});
test('spreadsheet formulas are treated as text',()=>{
 for(const value of ['=1+1','+SUM(A1)','-1+2','@IMPORT','  =danger']){
  assert.ok(billingCsvCell(value).startsWith('"\''),'unsafe cell '+value);
 }
});
test('export clearly says unposted and isolates properties',()=>{
 const csv=billingPaymentDraftCsv([{customer_id:'c',pricing_id:'p',period:'2026-12',amount:200,method:'cash',date:'2026-12-13'}],[{id:'c',name:'Sandy'}],[{id:'p',property_id:'house'}],[{id:'house',address:'123 Main'}]);
 assert.match(csv,/UNPOSTED - NOT PROOF OF PAYMENT/);
 assert.match(csv,/123 Main/);
 assert.match(csv,/2026-12/);
 assert.equal(csv.trim().split('\r\n').length,2);
});
