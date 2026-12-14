const {test}=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const vm=require('node:vm');const source=fs.readFileSync('index.html','utf8');
function extract(name,next){const start=source.indexOf('function '+name+'(');const end=source.indexOf('\nfunction '+next+'(',start);assert.ok(start>=0&&end>start,'function '+name+' exists');return source.slice(start,end);}
const dateAdd=source.slice(source.indexOf('const dateAdd='),source.indexOf('\nconst show=',source.indexOf('const dateAdd=')));assert.ok(dateAdd,'dateAdd helper exists');const isSummer=extract('isSummer','nextVisit');const nextVisit=extract('nextVisit','previewRecurring');const context={Date};vm.createContext(context);vm.runInContext(dateAdd+'\n'+isSummer+'\n'+nextVisit,context);
test('year-round biweekly recurrence advances exactly 14 calendar days',()=>{assert.equal(context.nextVisit('2026-12-13','biweekly'),'2026-12-27');assert.equal(context.nextVisit('2027-01-03','biweekly'),'2027-01-17');});
test('year-round weekly recurrence advances seven days',()=>{assert.equal(context.nextVisit('2026-12-13','weekly'),'2026-12-20');});
test('monthly recurrence clamps end-of-month dates safely',()=>{assert.equal(context.nextVisit('2027-01-31','monthly'),'2027-02-28');assert.equal(context.nextVisit('2028-01-31','monthly'),'2028-02-29');});
test('seasonal schedule switches winter to weekly summer cadence',()=>{assert.equal(context.nextVisit('2027-03-28','seasonal'),'2027-04-04');});

test('new recurring schedules default to year-round biweekly without changing saved schedules',()=>{
 assert.match(source,/\(r\?\.frequency\|\|'biweekly'\)===v/);
 assert.match(source,/\['biweekly','Biweekly year-round'\]/);
 assert.match(source,/Default: biweekly year-round/);
});

test('recurring generation rechecks existing jobs after owner confirms',()=>{
 const start=source.indexOf('async function generateRecurring(');
 const end=source.indexOf('\n(async()=>',start);
 assert.ok(start>=0&&end>start);
 const body=source.slice(start,end);
 assert.match(body,/if\(!confirm\(/);
 assert.match(body,/const \{data:existing,error:checkError\}=await client\.from\('jobs'\)/);
 assert.match(body,/const freshMissing=missing\.filter/);
 assert.match(body,/insert\(freshMissing\.map/);
 assert.match(body,/if\(!freshMissing\.length\)/);
});

test('database unique index blocks simultaneous duplicate generated visits',()=>{
 const sql=require('node:fs').readFileSync(require('node:path').join(__dirname,'../sql/staging-recurring-generated-visit-unique.sql'),'utf8');
 assert.match(sql,/create unique index if not exists staging_unique_generated_recurring_visit/i);
 assert.match(sql,/property_id,scheduled_date,lower\(btrim\(service_type\)\)/i);
 assert.match(sql,/where description = 'Generated from recurring schedule'/i);
 assert.match(source,/error\.code==='23505'/);
});
