-- REVIEW-ONLY SQL DRAFT. DO NOT RUN ON LIVE SUPABASE WITHOUT EXPLICIT APPROVAL.
-- Verified: job_assignments has UNIQUE(job_id, contractor_id).
-- Verified RLS: owner_access_job_assignments (ALL), contractor_read_own_assignments (SELECT).
-- Invoker function relies on existing owner-only UPDATE policy and explicitly checks ownership.
BEGIN;
ALTER TABLE public.job_assignments
  ADD COLUMN route_stop_order integer
  CONSTRAINT job_assignments_route_stop_order_positive
  CHECK (route_stop_order IS NULL OR route_stop_order > 0);

CREATE OR REPLACE FUNCTION public.green_team_save_worker_route(
  p_contractor_id uuid, p_day date, p_stops jsonb
) RETURNS integer
LANGUAGE plpgsql SECURITY INVOKER
SET search_path = ''
AS $function$
DECLARE
  v_count integer;
  v_expected integer;
  v_actual integer;
  v_changed integer;
BEGIN
  IF (SELECT auth.uid()) IS NULL OR NOT (SELECT public.is_green_team_owner()) THEN
    RAISE EXCEPTION 'Owner access required';
  END IF;
  IF p_contractor_id IS NULL OR p_day IS NULL OR p_stops IS NULL
     OR jsonb_typeof(p_stops) <> 'array' THEN
    RAISE EXCEPTION 'Invalid route request';
  END IF;
  -- Serialize saves for the same worker/date, even when there are no assignments.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_contractor_id::text || ':' || p_day::text, 7171)
  );
  -- Lock the contractor row so concurrent assignment INSERTs referencing this
  -- contractor cannot pass their FK key-share lock until this transaction ends.
  -- Assignment writers that modify existing rows must still coordinate on row locks.
  PERFORM c.id FROM public.contractors c
   WHERE c.id = p_contractor_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Worker not found'; END IF;
  -- Lock every job currently scheduled for the day, including unassigned jobs.
  -- This blocks concurrent date moves and new assignment FK references to these jobs.
  PERFORM j.id FROM public.jobs j
   WHERE j.scheduled_date = p_day ORDER BY j.id FOR UPDATE;
  -- Lock worker assignments, including assignments to jobs that could be moved
  -- onto this date by another writer. Job-date edits need a shared locking protocol.
  PERFORM ja.id FROM public.job_assignments ja
   WHERE ja.contractor_id = p_contractor_id
   ORDER BY ja.id FOR UPDATE;
  SELECT count(*) INTO v_count FROM jsonb_array_elements(p_stops);
  IF v_count = 0 OR v_count > 1000 THEN RAISE EXCEPTION 'Invalid route size'; END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_stops) item
    WHERE jsonb_typeof(item) <> 'object'
       OR NOT (item ? 'id') OR NOT (item ? 'expected_order')
       OR (item->>'id') IS NULL
       OR (item->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
       OR NOT (item ? 'expected_order')
       OR ((item->'expected_order') IS DISTINCT FROM 'null'::jsonb
          AND (jsonb_typeof(item->'expected_order') <> 'number'
               OR (item->>'expected_order') !~ '^[1-9][0-9]*
  ) THEN
    RAISE EXCEPTION 'Invalid route stop payload';
  END IF;
  SELECT count(DISTINCT item->>'id') INTO v_expected FROM jsonb_array_elements(p_stops) item;
  IF v_expected <> v_count THEN RAISE EXCEPTION 'Duplicate route assignments'; END IF;
  SELECT count(*) INTO v_actual FROM public.job_assignments ja
    JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.contractor_id = p_contractor_id AND j.scheduled_date = p_day;
  IF v_actual <> v_count THEN RAISE EXCEPTION 'Route assignments changed; refresh'; END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_stops) item
    LEFT JOIN public.job_assignments ja ON ja.id = (item->>'id')::uuid
    LEFT JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.id IS NULL OR ja.contractor_id IS DISTINCT FROM p_contractor_id
      OR j.scheduled_date IS DISTINCT FROM p_day
      OR coalesce(to_jsonb(ja.route_stop_order), 'null'::jsonb) IS DISTINCT FROM item->'expected_order'
  ) THEN
    RAISE EXCEPTION 'Route snapshot is stale; refresh';
  END IF;
  WITH proposed AS (
    SELECT (item->>'id')::uuid AS id, ordinality::integer AS new_order
    FROM jsonb_array_elements(p_stops) WITH ORDINALITY AS t(item,ordinality)
  )
  UPDATE public.job_assignments ja
    SET route_stop_order = proposed.new_order
    FROM proposed WHERE ja.id = proposed.id;
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  IF v_changed <> v_count THEN RAISE EXCEPTION 'Incomplete route save'; END IF;
  RETURN v_changed;
END;
$function$;
REVOKE ALL ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) TO authenticated;
COMMIT;

-- Before approval: validate with non-production database and inspect grants, policies,
-- deadlock ordering across existing assignment writers, date moves from other days,
-- schema exposure, and rollback plan. Existing writers may need the same lock order.
-- Test with a non-production database before approval; this draft is NOT deployed.

       OR (item->'expected_order') IS DISTINCT FROM 'null'::jsonb
          AND jsonb_typeof(item->'expected_order') <> 'number'
  ) THEN
    RAISE EXCEPTION 'Invalid route stop payload';
  END IF;
  SELECT count(DISTINCT item->>'id') INTO v_expected FROM jsonb_array_elements(p_stops) item;
  IF v_expected <> v_count THEN RAISE EXCEPTION 'Duplicate route assignments'; END IF;
  SELECT count(*) INTO v_actual FROM public.job_assignments ja
    JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.contractor_id = p_contractor_id AND j.scheduled_date = p_day;
  IF v_actual <> v_count THEN RAISE EXCEPTION 'Route assignments changed; refresh'; END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_stops) item
    LEFT JOIN public.job_assignments ja ON ja.id = (item->>'id')::uuid
    LEFT JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.id IS NULL OR ja.contractor_id IS DISTINCT FROM p_contractor_id
      OR j.scheduled_date IS DISTINCT FROM p_day
      OR to_jsonb(ja.route_stop_order) IS DISTINCT FROM item->'expected_order'
  ) THEN
    RAISE EXCEPTION 'Route snapshot is stale; refresh';
  END IF;
  WITH proposed AS (
    SELECT (item->>'id')::uuid AS id, ordinality::integer AS new_order
    FROM jsonb_array_elements(p_stops) WITH ORDINALITY AS t(item,ordinality)
  )
  UPDATE public.job_assignments ja
    SET route_stop_order = proposed.new_order
    FROM proposed WHERE ja.id = proposed.id;
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  IF v_changed <> v_count THEN RAISE EXCEPTION 'Incomplete route save'; END IF;
  RETURN v_changed;
END;
$function$;
REVOKE ALL ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) TO authenticated;
COMMIT;

-- Before approval: validate with non-production database and inspect grants, policies,
-- concurrency with assignment inserts, schema exposure, and rollback plan.
))
  ) THEN
    RAISE EXCEPTION 'Invalid route stop payload';
  END IF;
  SELECT count(DISTINCT item->>'id') INTO v_expected FROM jsonb_array_elements(p_stops) item;
  IF v_expected <> v_count THEN RAISE EXCEPTION 'Duplicate route assignments'; END IF;
  SELECT count(*) INTO v_actual FROM public.job_assignments ja
    JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.contractor_id = p_contractor_id AND j.scheduled_date = p_day;
  IF v_actual <> v_count THEN RAISE EXCEPTION 'Route assignments changed; refresh'; END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_stops) item
    LEFT JOIN public.job_assignments ja ON ja.id = (item->>'id')::uuid
    LEFT JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.id IS NULL OR ja.contractor_id IS DISTINCT FROM p_contractor_id
      OR j.scheduled_date IS DISTINCT FROM p_day
      OR coalesce(to_jsonb(ja.route_stop_order), 'null'::jsonb) IS DISTINCT FROM item->'expected_order'
  ) THEN
    RAISE EXCEPTION 'Route snapshot is stale; refresh';
  END IF;
  WITH proposed AS (
    SELECT (item->>'id')::uuid AS id, ordinality::integer AS new_order
    FROM jsonb_array_elements(p_stops) WITH ORDINALITY AS t(item,ordinality)
  )
  UPDATE public.job_assignments ja
    SET route_stop_order = proposed.new_order
    FROM proposed WHERE ja.id = proposed.id;
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  IF v_changed <> v_count THEN RAISE EXCEPTION 'Incomplete route save'; END IF;
  RETURN v_changed;
END;
$function$;
REVOKE ALL ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) TO authenticated;
COMMIT;

-- Before approval: validate with non-production database and inspect grants, policies,
-- deadlock ordering across existing assignment writers, date moves from other days,
-- schema exposure, and rollback plan. Existing writers may need the same lock order.
-- Test with a non-production database before approval; this draft is NOT deployed.

       OR (item->'expected_order') IS DISTINCT FROM 'null'::jsonb
          AND jsonb_typeof(item->'expected_order') <> 'number'
  ) THEN
    RAISE EXCEPTION 'Invalid route stop payload';
  END IF;
  SELECT count(DISTINCT item->>'id') INTO v_expected FROM jsonb_array_elements(p_stops) item;
  IF v_expected <> v_count THEN RAISE EXCEPTION 'Duplicate route assignments'; END IF;
  SELECT count(*) INTO v_actual FROM public.job_assignments ja
    JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.contractor_id = p_contractor_id AND j.scheduled_date = p_day;
  IF v_actual <> v_count THEN RAISE EXCEPTION 'Route assignments changed; refresh'; END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_stops) item
    LEFT JOIN public.job_assignments ja ON ja.id = (item->>'id')::uuid
    LEFT JOIN public.jobs j ON j.id = ja.job_id
    WHERE ja.id IS NULL OR ja.contractor_id IS DISTINCT FROM p_contractor_id
      OR j.scheduled_date IS DISTINCT FROM p_day
      OR to_jsonb(ja.route_stop_order) IS DISTINCT FROM item->'expected_order'
  ) THEN
    RAISE EXCEPTION 'Route snapshot is stale; refresh';
  END IF;
  WITH proposed AS (
    SELECT (item->>'id')::uuid AS id, ordinality::integer AS new_order
    FROM jsonb_array_elements(p_stops) WITH ORDINALITY AS t(item,ordinality)
  )
  UPDATE public.job_assignments ja
    SET route_stop_order = proposed.new_order
    FROM proposed WHERE ja.id = proposed.id;
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  IF v_changed <> v_count THEN RAISE EXCEPTION 'Incomplete route save'; END IF;
  RETURN v_changed;
END;
$function$;
REVOKE ALL ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.green_team_save_worker_route(uuid,date,jsonb) TO authenticated;
COMMIT;

-- Before approval: validate with non-production database and inspect grants, policies,
-- concurrency with assignment inserts, schema exposure, and rollback plan.
