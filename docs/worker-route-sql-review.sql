-- REVIEW ONLY: DO NOT APPLY TO THE LIVE DATABASE WITHOUT EXPLICIT APPROVAL.
-- Requires nonproduction integration tests and concurrent-writer review.
BEGIN;
ALTER TABLE public.job_assignments
 ADD COLUMN route_stop_order integer
 CONSTRAINT job_assignments_route_stop_order_positive
 CHECK (route_stop_order IS NULL OR route_stop_order > 0);

CREATE OR REPLACE FUNCTION public.green_team_save_worker_route(
 p_contractor_id uuid, p_day date, p_stops jsonb
) RETURNS integer
LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $worker_route$
DECLARE
 v_count integer;
 v_distinct integer;
 v_actual integer;
 v_changed integer;
BEGIN
 IF auth.uid() IS NULL OR NOT public.is_green_team_owner() THEN
  RAISE EXCEPTION 'Owner access required';
 END IF;
 IF p_contractor_id IS NULL OR p_day IS NULL OR p_stops IS NULL
    OR jsonb_typeof(p_stops) <> 'array' THEN
  RAISE EXCEPTION 'Invalid route request';
 END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(
  pg_catalog.hashtextextended(p_contractor_id::text || ':' || p_day::text, 7171)
 );
 PERFORM c.id FROM public.contractors c WHERE c.id = p_contractor_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Worker not found'; END IF;
 PERFORM j.id FROM public.jobs j WHERE j.scheduled_date = p_day
  ORDER BY j.id FOR UPDATE;
 PERFORM a.id FROM public.job_assignments a
  WHERE a.contractor_id = p_contractor_id ORDER BY a.id FOR UPDATE;

 SELECT count(*) INTO v_count FROM jsonb_array_elements(p_stops);
 IF v_count < 1 OR v_count > 1000 THEN RAISE EXCEPTION 'Invalid route size'; END IF;
 IF EXISTS (
  SELECT 1 FROM jsonb_array_elements(p_stops) item
  WHERE jsonb_typeof(item) <> 'object'
    OR NOT (item ? 'id') OR jsonb_typeof(item->'id') <> 'string'
    OR (item->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    OR NOT (item ? 'expected_status')
    OR jsonb_typeof(item->'expected_status') <> 'string'
    OR NOT (item ? 'expected_order')
    OR (item->'expected_order' <> 'null'::jsonb AND
       (jsonb_typeof(item->'expected_order') <> 'number'
        OR (item->>'expected_order') !~ '^[1-9][0-9]*$'))
 ) THEN
  RAISE EXCEPTION 'Invalid route stop payload';
 END IF;
 SELECT count(DISTINCT item->>'id') INTO v_distinct
 FROM jsonb_array_elements(p_stops) item;
 IF v_distinct <> v_count THEN RAISE EXCEPTION 'Duplicate route assignments'; END IF;
 SELECT count(*) INTO v_actual
 FROM public.job_assignments a JOIN public.jobs j ON j.id = a.job_id
 WHERE a.contractor_id = p_contractor_id AND j.scheduled_date = p_day;
 IF v_actual <> v_count THEN RAISE EXCEPTION 'Route assignments changed; refresh'; END IF;
 IF EXISTS (
  SELECT 1 FROM jsonb_array_elements(p_stops) item
  LEFT JOIN public.job_assignments a ON a.id = (item->>'id')::uuid
  LEFT JOIN public.jobs j ON j.id = a.job_id
  WHERE a.id IS NULL OR a.contractor_id IS DISTINCT FROM p_contractor_id
    OR j.scheduled_date IS DISTINCT FROM p_day
    OR a.status IS DISTINCT FROM item->>'expected_status'
    OR coalesce(to_jsonb(a.route_stop_order), 'null'::jsonb)
       IS DISTINCT FROM item->'expected_order'
 ) THEN
  RAISE EXCEPTION 'Route snapshot is stale; refresh';
 END IF;
 WITH proposed AS (
  SELECT (item->>'id')::uuid id, ordinality::integer new_order
  FROM jsonb_array_elements(p_stops) WITH ORDINALITY AS t(item,ordinality)
 )
 UPDATE public.job_assignments a SET route_stop_order = proposed.new_order
 FROM proposed WHERE a.id = proposed.id;
 GET DIAGNOSTICS v_changed = ROW_COUNT;
 IF v_changed <> v_count THEN RAISE EXCEPTION 'Incomplete route save'; END IF;
 RETURN v_changed;
END;
$worker_route$;
REVOKE ALL ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) TO authenticated;
COMMIT;

-- REQUIRED BEFORE DEPLOYMENT:
-- Verify current schema/RLS/grants; run SQL parser and transactional tests on staging.
-- Test null initial order, two workers sharing jobs, stale status and order, wrong worker/day,
-- unauthorized role, changed schedule, concurrent inserts/date moves, and deadlocks.
-- Other writers may need to adopt the same locking order for complete concurrency safety.
