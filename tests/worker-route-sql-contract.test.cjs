// Run with: node --test tests/worker-route-sql-contract.test.cjs
// Static safety checks only. These DO NOT replace a staging PostgreSQL integration test.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const sql=fs.readFileSync(path.join(__dirname,'../docs/worker-route-sql-review.sql'),'utf8');
const normalized=sql.replace(/--[^\n]*/g,'');
test('one transactional invoker RPC definition',()=>{
 assert.equal((normalized.match(/CREATE\s+OR\s+REPLACE\s+FUNCTION/gi)||[]).length,1);
 assert.match(normalized,/BEGIN\s*;[\s\S]*COMMIT\s*;/i);
 assert.match(normalized,/SECURITY\s+INVOKER/i);
 assert.match(normalized,/SET\s+search_path\s*=\s*''/i);
});
test('owner authorization and restricted RPC grants',()=>{
 assert.match(normalized,/auth\.uid\(\)\s+IS\s+NULL/i);
 assert.match(normalized,/public\.is_green_team_owner\(\)/i);
 assert.match(normalized,/REVOKE\s+ALL\s+ON\s+FUNCTION[\s\S]*FROM\s+PUBLIC,\s*anon/i);
 assert.match(normalized,/GRANT\s+EXECUTE\s+ON\s+FUNCTION[\s\S]*TO\s+authenticated/i);
});
test('stale snapshot, missing assignments and duplicates fail closed',()=>{
 for(const token of ['Route snapshot is stale','Route assignments changed','Duplicate route assignments','Incomplete route save'])assert.ok(sql.includes(token),token);
 assert.match(normalized,/coalesce\s*\(\s*to_jsonb\(a\.route_stop_order\)\s*,\s*'null'::jsonb\s*\)/i);
 assert.match(normalized,/count\s*\(\s*DISTINCT\s+item->>'id'\s*\)/i);
});
test('route save cannot update pay, schedule or recurring dates',()=>{
 const update=normalized.match(/UPDATE\s+public\.job_assignments\s+a\s+SET\s+([\s\S]*?)\s+FROM\s+proposed/i);
 assert.ok(update,'assignment update exists');
 assert.match(update[1],/^route_stop_order\s*=\s*proposed\.new_order\s*$/i);
 assert.doesNotMatch(normalized,/UPDATE\s+public\.jobs\b/i);
});
test('payload size, IDs, and per-worker date are checked',()=>{
 assert.match(normalized,/v_count\s*<\s*1\s+OR\s+v_count\s*>\s*1000/i);
 assert.match(normalized,/item->>'id'\)\s*!~\*/i);
 assert.match(normalized,/a\.contractor_id\s*=\s*p_contractor_id\s+AND\s+j\.scheduled_date\s*=\s*p_day/i);
});

test('transaction rejects assignment status changed after preview',()=>{
 assert.match(normalized,/item\s*\?\s*'expected_status'/i);
 assert.match(normalized,/jsonb_typeof\(item->'expected_status'\)\s*<>\s*'string'/i);
 assert.match(normalized,/a\.status\s+IS\s+DISTINCT\s+FROM\s+item->>'expected_status'/i);
});
