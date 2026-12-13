-- Permission checks in disposable PostgreSQL, never on the live database.
\set ON_ERROR_STOP on
DO $test$
BEGIN
 IF has_function_privilege('anon','public.green_team_save_worker_route(uuid,date,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Anonymous role can execute worker route save'; END IF;
 IF NOT has_function_privilege('authenticated','public.green_team_save_worker_route(uuid,date,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Authenticated role cannot execute worker route save'; END IF;
 IF NOT EXISTS (
  SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='green_team_save_worker_route'
   AND NOT p.prosecdef
 ) THEN RAISE EXCEPTION 'Worker route function must use invoker security'; END IF;
 RAISE NOTICE 'Function permissions and invoker checks passed';
END
$test$;
-- Test actual role execution, not only catalog permissions.
SET ROLE anon;
DO $test$
BEGIN
 BEGIN
  PERFORM public.green_team_save_worker_route(
   '11111111-1111-1111-1111-111111111111','2026-12-14','[]'::jsonb
  );
  RAISE EXCEPTION 'Anonymous execution unexpectedly succeeded';
 EXCEPTION WHEN insufficient_privilege THEN
  NULL;
 END;
END
$test$;
RESET ROLE;

-- An authenticated user without owner access must also be denied.
-- These are disposable test session settings, not production authentication.
SELECT set_config('test.user_id','88888888-8888-8888-8888-888888888888',false);
SELECT set_config('test.is_owner','false',false);
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_green_team_owner() TO authenticated;
SET ROLE authenticated;
DO $test$
BEGIN
 BEGIN
  PERFORM public.green_team_save_worker_route(
   '11111111-1111-1111-1111-111111111111','2026-12-14',
   '[{"id":"aaaaaaaa-0000-0000-0000-000000000001","expected_order":null,"expected_status":"offered"}]'::jsonb
  );
  RAISE EXCEPTION 'Nonowner authenticated execution unexpectedly succeeded';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM <> 'Owner access required' THEN RAISE; END IF;
 END;
END
$test$;
RESET ROLE;
