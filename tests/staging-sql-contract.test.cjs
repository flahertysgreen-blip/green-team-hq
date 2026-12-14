// Read-only staging SQL contract checks. Run: node --test tests/staging-sql-contract.test.cjs
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const root=path.resolve(__dirname,'..');
const route=fs.readFileSync(path.join(root,'sql/staging-worker-route-order.sql'),'utf8');
const pay=fs.readFileSync(path.join(root,'sql/staging-recurring-pay-rules.sql'),'utf8');
const owner=fs.readFileSync(path.join(root,'index.html'),'utf8');
const employee=fs.readFileSync(path.join(root,'employee.html'),'utf8');

test('both browser entry points use the isolated staging project',()=>{
  for(const [name,html] of [['owner',owner],['employee',employee]]){
    assert.match(html,/novcnpbzdoqjjixrctuh\.supabase\.co/,name);
    assert.doesNotMatch(html,/fwosqywzvxryapgcjpli\.supabase\.co/,name);
  }
});
test('worker route migration requires owner authorization and atomic stale checks',()=>{
  assert.match(route,/green_team_save_worker_route\s*\(/i);
  assert.match(route,/auth\.uid\(\) is null/i);
  assert.match(route,/public\.owner_accounts/i);
  assert.match(route,/for update of a/i);
  assert.match(route,/v_actual <> v_expected/i);
  assert.match(route,/count\(distinct/i);
  assert.match(route,/a\.status = v_row\.expected_status/i);
  assert.match(route,/a\.route_stop_order is not distinct from v_row\.expected_order/i);
  assert.match(route,/raise exception 'Stale or unauthorized assignment/i);
  assert.match(route,/revoke all on function/i);
  assert.doesNotMatch(route,/security definer/i);
});
test('pay rules are owner-only and validate customer-property association',()=>{
  assert.match(pay,/create table if not exists public\.recurring_pay_rules/i);
  assert.match(pay,/labor_budget numeric\(12,2\) not null check \(labor_budget >= 0\)/i);
  assert.match(pay,/property_id uuid references public\.properties/i);
  assert.match(pay,/p\.customer_id = new\.customer_id/i);
  assert.match(pay,/enable row level security/i);
  assert.match(pay,/create policy recurring_pay_rules_owner_only/i);
  assert.match(pay,/public\.owner_accounts/i);
  assert.match(pay,/revoke all on public\.recurring_pay_rules from public, anon/i);
});
test('staging SQL is not a production data copy',()=>{
  for(const sql of [route,pay]){
    assert.doesNotMatch(sql,/\b(copy\s+[^;]*from|insert\s+into\s+public\.customers|create\s+user)\b/i);
    assert.match(sql,/\bbegin;/i);
    assert.match(sql,/\bcommit;/i);
  }
});

test('accepted or assigned crew pay is locked in the database RPC',()=>{
  const sql=fs.readFileSync(path.join(root,'sql/staging-owner-pay-accepted-lock.sql'),'utf8');
  assert.match(sql,/lower\(trim\(a\.status\)\) not in \('accepted','assigned'\)/i);
  assert.match(sql,/a\.accepted_at is null/i);
  assert.match(sql,/a\.agreed_pay is not distinct from p_expected_pay/i);
  assert.match(sql,/owner_accounts/i);
  assert.match(sql,/revoke all on function/i);
});
test('owner membership and dangerous table privileges are restricted',()=>{
  const lock=fs.readFileSync(path.join(root,'sql/staging-lock-owner-accounts-privileges.sql'),'utf8');
  const grants=fs.readFileSync(path.join(root,'sql/staging-revoke-broad-table-privileges.sql'),'utf8');
  assert.match(lock,/grant select on public\.owner_accounts to authenticated/i);
  assert.match(lock,/revoke all on public\.owner_accounts/i);
  assert.match(grants,/revoke truncate,references,trigger/i);
});

test('worker activity accepts actionable status regardless of capitalization',()=>{
  const sql=fs.readFileSync(path.join(root,'sql/staging-worker-activity-status-normalization.sql'),'utf8');
  assert.match(sql,/lower\(trim\(a\.status\)\) in \('accepted','assigned'\)/i);
  assert.match(sql,/user_id=\(select auth\.uid\(\)\)/i);
  assert.match(sql,/revoke all on function/i);
});

test('recurring service schedules are owner-only with fixed allowed frequencies',()=>{
 const sql=fs.readFileSync(path.join(root,'sql/staging-recurring-services.sql'),'utf8');
 assert.match(sql,/frequency in \('weekly','biweekly','monthly','seasonal'\)/i);
 assert.match(sql,/alter table public\.recurring_services enable row level security/i);
 assert.match(sql,/public\.green_team_is_owner\(\)/i);
 assert.match(sql,/revoke all on public\.recurring_services from public,anon/i);
});
test('global daily route saves reject stale or duplicate job lists',()=>{
 const sql=fs.readFileSync(path.join(root,'sql/staging-global-route-order.sql'),'utf8');
 assert.match(sql,/public\.green_team_is_owner\(\)/i);
 assert.match(sql,/count\(distinct x->>'id'\)/i);
 assert.match(sql,/for update/i);
 assert.match(sql,/route changed; refresh before saving/i);
 assert.match(sql,/revoke all on function/i);
});

test('owner can withdraw a pending offer with proposed pay, but not accepted work',()=>{
 const sql=fs.readFileSync(path.join(root,'sql/staging-withdraw-paid-pending-offers.sql'),'utf8');
 assert.match(sql,/lower\(trim\(status\)\) in \('offered','pending'\)/i);
 assert.match(sql,/accepted_at is null/i);
 assert.doesNotMatch(sql,/agreed_pay is null/i);
 assert.match(sql,/owner_accounts/i);
 assert.match(sql,/revoke all on function/i);
});

test('worker accepts only their own pending offers without payroll grants',()=>{
 const sql=fs.readFileSync(path.join(root,'sql/staging-worker-accept-offer.sql'),'utf8');
 assert.match(sql,/user_id=\(select auth\.uid\(\)\)/i);
 assert.match(sql,/a\.contractor_id=v_worker/i);
 assert.match(sql,/lower\(trim\(a\.status\)\)='offered'/i);
 assert.match(sql,/accepted_at=now\(\)/i);
 assert.match(sql,/revoke all on function/i);
 assert.match(employee,/green_team_worker_accept_offer/);
 assert.match(employee,/data-accept/);
});

test('inactive workers cannot retain access to jobs, addresses, assignments or history',()=>{
 const sql=fs.readFileSync(path.join(root,'sql/staging-active-worker-route-access.sql'),'utf8');
 for(const name of ['green_team_is_assigned','green_team_is_assigned_property']){
  const start=sql.indexOf('public.'+name+'(');
  assert.ok(start>=0);
  const body=sql.slice(start,sql.indexOf('$function$;',start));
  assert.match(body,/c\.active is true and c\.user_id=\(select auth\.uid\(\)\)/i);
 }
 for(const policy of ['identity','assignments','activity']){
  const start=sql.indexOf('alter policy staging_worker_'+policy+' ');
  assert.ok(start>=0);
  const body=sql.slice(start,sql.indexOf(';',start));
  assert.match(body,/active is true/i);
  assert.match(body,/user_id=\(select auth\.uid\(\)\)/i);
 }
});
test('owner batch pay RPC preserves existing approval locks and rejects changed rounds',()=>{
 const sql=fs.readFileSync(path.join(root,'sql/staging-owner-pay-batch.sql'),'utf8');
 assert.match(sql,/security definer set search_path = ''/i);
 const authorization=sql.indexOf('from public.owner_accounts where user_id=(select auth.uid())');
 const write=sql.indexOf('perform public.green_team_owner_update_assignment_pay(');
 assert.ok(authorization>=0&&write>authorization);
 assert.match(sql,/v_actual is distinct from v_expected/);
 assert.match(sql,/v_total is distinct from v_budget/);
 assert.match(sql,/a\.accepted_at is null and a\.pay_approved is false/);
 assert.match(sql,/r\.expected_pay,false,r\.agreed_pay,false/);
 assert.match(sql,/revoke all on function public\.green_team_owner_apply_pay_batch\(date,jsonb\) from public,anon,authenticated/i);
 const apply=owner.slice(owner.indexOf('async function applyPayAllocation()'),owner.indexOf('let invoiceRequest='));
 assert.match(apply,/client\.rpc\('green_team_owner_apply_pay_batch'/);
 assert.doesNotMatch(apply,/\.update\(/);
});
