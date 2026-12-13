-- Runs ONLY in disposable CI Postgres after fixture and proposed SQL.
\set ON_ERROR_STOP on
DO $test$
DECLARE
 route jsonb := '[{"id":"bbbbbbbb-0000-0000-0000-000000000002","expected_order":null,"expected_status":"accepted"},{"id":"aaaaaaaa-0000-0000-0000-000000000001","expected_order":null,"expected_status":"offered"}]'::jsonb;
 before_pay numeric;
 result_count integer;
BEGIN
 -- Each psql invocation uses a new session; set fixture identity here.
 PERFORM set_config('test.user_id','99999999-9999-9999-9999-999999999999',true);
 PERFORM set_config('test.is_owner','true',true);
 SELECT agreed_pay INTO before_pay FROM public.job_assignments
 WHERE id='aaaaaaaa-0000-0000-0000-000000000001';
 SELECT public.green_team_save_worker_route('11111111-1111-1111-1111-111111111111','2026-12-14',route) INTO result_count;
 IF result_count<>2 THEN RAISE EXCEPTION 'Expected two saved stops'; END IF;
 IF (SELECT route_stop_order FROM public.job_assignments WHERE id='bbbbbbbb-0000-0000-0000-000000000002')<>1
 OR (SELECT route_stop_order FROM public.job_assignments WHERE id='aaaaaaaa-0000-0000-0000-000000000001')<>2
 THEN RAISE EXCEPTION 'Wrong stop sequence'; END IF;
 IF (SELECT agreed_pay FROM public.job_assignments WHERE id='aaaaaaaa-0000-0000-0000-000000000001')<>before_pay
 THEN RAISE EXCEPTION 'Worker pay changed'; END IF;
 IF (SELECT route_stop_order FROM public.job_assignments WHERE id='cccccccc-0000-0000-0000-000000000003') IS NOT NULL
 THEN RAISE EXCEPTION 'Other worker route changed'; END IF;
 BEGIN
  PERFORM public.green_team_save_worker_route('11111111-1111-1111-1111-111111111111','2026-12-14',route);
  RAISE EXCEPTION 'Stale order was accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM='Stale order was accepted' THEN RAISE; END IF;
 END;
 UPDATE public.job_assignments SET status='accepted'
 WHERE id='aaaaaaaa-0000-0000-0000-000000000001';
 BEGIN
  PERFORM public.green_team_save_worker_route('11111111-1111-1111-1111-111111111111','2026-12-14',
   '[{"id":"bbbbbbbb-0000-0000-0000-000000000002","expected_order":1,"expected_status":"accepted"},{"id":"aaaaaaaa-0000-0000-0000-000000000001","expected_order":2,"expected_status":"offered"}]'::jsonb);
  RAISE EXCEPTION 'Stale status was accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM='Stale status was accepted' THEN RAISE; END IF;
 END;
 PERFORM set_config('test.is_owner','false',true);
 BEGIN
  PERFORM public.green_team_save_worker_route('11111111-1111-1111-1111-111111111111','2026-12-14','[]'::jsonb);
  RAISE EXCEPTION 'Nonowner was accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM='Nonowner was accepted' THEN RAISE; END IF;
 END;
 PERFORM set_config('test.is_owner','true',true);
 -- Reject duplicate IDs and preserve the already saved sequence.
 BEGIN
  PERFORM public.green_team_save_worker_route('11111111-1111-1111-1111-111111111111','2026-12-14',
   '[{"id":"bbbbbbbb-0000-0000-0000-000000000002","expected_order":1,"expected_status":"accepted"},{"id":"bbbbbbbb-0000-0000-0000-000000000002","expected_order":1,"expected_status":"accepted"}]'::jsonb);
  RAISE EXCEPTION 'Duplicate assignment was accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM='Duplicate assignment was accepted' THEN RAISE; END IF;
 END;
 IF (SELECT route_stop_order FROM public.job_assignments WHERE id='aaaaaaaa-0000-0000-0000-000000000001')<>2
 THEN RAISE EXCEPTION 'Rejected save changed existing order'; END IF;
 -- Reject another worker's assignment and a mismatched service day.
 BEGIN
  PERFORM public.green_team_save_worker_route('22222222-2222-2222-2222-222222222222','2026-12-14',
   '[{"id":"aaaaaaaa-0000-0000-0000-000000000001","expected_order":2,"expected_status":"accepted"}]'::jsonb);
  RAISE EXCEPTION 'Wrong-worker assignment was accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM='Wrong-worker assignment was accepted' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM public.green_team_save_worker_route('11111111-1111-1111-1111-111111111111','2026-12-15',
   '[{"id":"bbbbbbbb-0000-0000-0000-000000000002","expected_order":1,"expected_status":"accepted"}]'::jsonb);
  RAISE EXCEPTION 'Wrong-day assignment was accepted';
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM='Wrong-day assignment was accepted' THEN RAISE; END IF;
 END;
 IF (SELECT route_stop_order FROM public.job_assignments WHERE id='cccccccc-0000-0000-0000-000000000003') IS NOT NULL
 THEN RAISE EXCEPTION 'Rejected save changed another worker'; END IF;
 RAISE NOTICE 'Worker route integration assertions passed';
END
$test$;
