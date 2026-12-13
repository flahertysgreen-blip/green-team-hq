const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const sql=fs.readFileSync(path.join(__dirname,'..','billing-schema-v2-design.sql'),'utf8');
test('all PL/pgSQL function bodies have matching dollar delimiters',()=>{
 const open=(sql.match(/as \$sql\$/g)||[]).length;
 const close=(sql.match(/end \$sql\$;/g)||[]).length;
 assert.ok(open>=3);
 assert.equal(open,close);
 assert.doesNotMatch(sql,/as \$\s*\nbegin/);
 assert.doesNotMatch(sql,/end \$;/);
});
test('all billing tables have RLS and owner policies',()=>{
 for(const table of ['billing_subscriptions','billing_cycles','billing_payment_entries']){
  assert.ok(sql.includes('alter table public.'+table+' enable row level security;'));
  assert.ok(sql.includes('create policy '+table+'_owner'));
 }
});
test('balances use invoker permissions and exclude voided payments',()=>{
 for(const view of ['billing_invoice_balances','billing_cycle_balances']){
  assert.ok(sql.includes('create or replace view public.'+view+'\nwith (security_invoker=true)'));
 }
 assert.ok((sql.match(/p\.voided_at is null/g)||[]).length>=2);
});
test('draft schema cannot initiate charges or messages',()=>{
 assert.doesNotMatch(sql,/http_post|net\.http|stripe\.charges|globalpayments\.charge/i);
 assert.match(sql,/NOT APPLIED/);
});

test('payment inserts require owner identity and cannot begin voided',()=>{
 assert.match(sql,/create or replace function public\.billing_payment_insert_guard\(\)/);
 assert.match(sql,/new\.recorded_by is distinct from auth\.uid\(\)/);
 assert.match(sql,/new\.voided_at is not null or new\.void_reason is not null/);
 assert.match(sql,/Only an authenticated owner may record payments/);
});

test('no billing cycle can be marked sent before an audited gateway exists',()=>{
 assert.match(sql,/create or replace function public\.billing_cycle_send_guard\(\)/);
 assert.match(sql,/if new\.status='sent' then/);
 assert.match(sql,/Sending disabled until owner-approved server-side billing gateway is live/);
 assert.match(sql,/before insert or update of status,subscription_id on public\.billing_cycles/);
});
test('cycle approval requires active verified subscription',()=>{
 assert.match(sql,/new\.status='approved'/);
 assert.match(sql,/s\.active=true and s\.verified_against_lawnbuddy=true/);
 assert.match(sql,/s\.verified_at is not null/);
});

test('paid billing cycles cannot be reassigned, repriced, or voided',()=>{
 assert.match(sql,/create or replace function public\.billing_cycle_paid_lock\(\)/);
 assert.match(sql,/p\.billing_cycle_id=old\.id and p\.voided_at is null/);
 for(const field of ['subscription_id','billing_month','amount','invoice_id']){
  assert.ok(sql.includes('new.'+field+' is distinct from old.'+field),'missing '+field);
 }
 assert.match(sql,/new\.status='void'/);
 assert.match(sql,/before update on public\.billing_cycles/);
});
