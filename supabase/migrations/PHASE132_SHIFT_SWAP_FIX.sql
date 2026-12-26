-- SmartHr Phase 132: Fix Shift Swap RPC column compatibility
-- Fixes:
--   1. `smarthr_effective_shift_for_date` previously referenced `replaced_at`
--      on `employee_default_shift_history`, which raises "column replaced_at
--      does not exist" if the table uses `changed_at` or lacks timestamps, and
--      checked history before current `employee_default_shifts`.
--   2. `review_shift_swap` and `assign_shift` previously hardcoded `assigned_at`
--      on `shift_assignments`, which fails if `assigned_at` column is absent.
-- Safe and idempotent to run once in Supabase SQL Editor.

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.shift_swap_requests') IS NOT NULL THEN
    ALTER TABLE public.shift_swap_requests
      ADD COLUMN IF NOT EXISTS reviewed_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
      ADD COLUMN IF NOT EXISTS reviewed_at timestamptz,
      ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now();
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.smarthr_effective_shift_for_date(
  p_employee_id uuid,
  p_date date
)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_shift_id uuid;
BEGIN
  SELECT sa.shift_id INTO v_shift_id
  FROM public.shift_assignments sa
  WHERE sa.employee_id = p_employee_id AND sa.work_date = p_date
  LIMIT 1;
  IF v_shift_id IS NOT NULL THEN
    RETURN v_shift_id;
  END IF;

  IF to_regclass('public.employee_default_shift_history') IS NOT NULL THEN
    EXECUTE $q$
      SELECT s.shift_id
      FROM (
        SELECT eds.shift_id, eds.effective_from, 1 AS rnk, null::timestamptz AS ts
          FROM public.employee_default_shifts eds
         WHERE eds.employee_id = $1 AND eds.effective_from <= $2
        UNION ALL
        SELECT h.shift_id, h.effective_from, 0 AS rnk,
               coalesce(
                 (to_jsonb(h) ->> 'replaced_at')::timestamptz,
                 (to_jsonb(h) ->> 'changed_at')::timestamptz
               ) AS ts
          FROM public.employee_default_shift_history h
         WHERE h.employee_id = $1 AND h.effective_from <= $2
      ) s
      ORDER BY s.effective_from DESC, s.rnk DESC, s.ts DESC NULLS LAST
      LIMIT 1
    $q$
      INTO v_shift_id
      USING p_employee_id, p_date;
  ELSE
    SELECT eds.shift_id INTO v_shift_id
    FROM public.employee_default_shifts eds
    WHERE eds.employee_id = p_employee_id AND eds.effective_from <= p_date
    ORDER BY eds.effective_from DESC
    LIMIT 1;
  END IF;

  RETURN v_shift_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_shift_swap(
  p_request_id uuid,
  p_approve boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_req public.shift_swap_requests%ROWTYPE;
  v_req_shift uuid;
  v_tgt_shift uuid;
BEGIN
  IF NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'Shifts module permission required';
  END IF;

  SELECT * INTO v_req FROM public.shift_swap_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND OR v_req.status <> 'pending' THEN
    RAISE EXCEPTION 'Shift swap request unavailable or already reviewed';
  END IF;
  IF v_req.requester_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot review your own shift swap request';
  END IF;

  IF p_approve THEN
    v_req_shift := public.smarthr_effective_shift_for_date(v_req.requester_id, v_req.work_date);
    v_tgt_shift := public.smarthr_effective_shift_for_date(v_req.target_employee_id, v_req.work_date);

    IF v_req_shift IS NULL OR v_tgt_shift IS NULL THEN
      RAISE EXCEPTION 'Both employees must have an assigned shift on that date before swapping';
    END IF;
    IF v_req_shift = v_tgt_shift THEN
      RAISE EXCEPTION 'Both employees already have the same shift on that date';
    END IF;

    INSERT INTO public.shift_assignments (employee_id, shift_id, work_date)
    VALUES (v_req.requester_id, v_tgt_shift, v_req.work_date)
    ON CONFLICT (employee_id, work_date) DO UPDATE
      SET shift_id = excluded.shift_id;

    INSERT INTO public.shift_assignments (employee_id, shift_id, work_date)
    VALUES (v_req.target_employee_id, v_req_shift, v_req.work_date)
    ON CONFLICT (employee_id, work_date) DO UPDATE
      SET shift_id = excluded.shift_id;

    IF EXISTS (
      SELECT 1
        FROM information_schema.columns
       WHERE table_schema = 'public'
         AND table_name = 'shift_assignments'
         AND column_name = 'assigned_at'
    ) THEN
      EXECUTE 'UPDATE public.shift_assignments SET assigned_at = now() WHERE work_date = $1 AND employee_id IN ($2, $3)'
        USING v_req.work_date, v_req.requester_id, v_req.target_employee_id;
    END IF;
  END IF;

  UPDATE public.shift_swap_requests
     SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
         reviewed_by = auth.uid(),
         reviewed_at = now()
   WHERE id = p_request_id;

  IF to_regclass('public.smarthr_notifications') IS NOT NULL THEN
    INSERT INTO public.smarthr_notifications (recipient_id, title, body, event_type)
    VALUES
      (
        v_req.requester_id,
        'Shift swap ' || CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
        'Your shift swap request for ' || v_req.work_date::text || ' was ' ||
          CASE WHEN p_approve THEN 'approved.' ELSE 'rejected.' END,
        'shift_swap'
      ),
      (
        v_req.target_employee_id,
        'Shift swap ' || CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
        'Shift swap scheduled on ' || v_req.work_date::text || ' was ' ||
          CASE WHEN p_approve THEN 'approved.' ELSE 'rejected.' END,
        'shift_swap'
      );
  END IF;

  IF to_regclass('public.audit_events') IS NOT NULL THEN
    INSERT INTO public.audit_events (actor_id, action, target_user_id, details)
    VALUES (
      auth.uid(),
      CASE WHEN p_approve THEN 'shift_swap_approved' ELSE 'shift_swap_rejected' END,
      v_req.requester_id,
      pg_catalog.jsonb_build_object(
        'request_id', p_request_id,
        'target_employee_id', v_req.target_employee_id,
        'work_date', v_req.work_date,
        'status', CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END
      )
    );
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assign_shift(p_employee uuid, p_shift uuid, p_date date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id = p_employee AND status = 'active') THEN
    RAISE EXCEPTION 'Employee inactive';
  END IF;
  INSERT INTO public.shift_assignments(employee_id, shift_id, work_date)
  VALUES(p_employee, p_shift, p_date)
  ON CONFLICT(employee_id, work_date) DO UPDATE
    SET shift_id = excluded.shift_id;
  IF EXISTS (
    SELECT 1
      FROM information_schema.columns
     WHERE table_schema = 'public'
       AND table_name = 'shift_assignments'
       AND column_name = 'assigned_at'
  ) THEN
    EXECUTE 'UPDATE public.shift_assignments SET assigned_at = now() WHERE employee_id = $1 AND work_date = $2'
      USING p_employee, p_date;
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.smarthr_effective_shift_for_date(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.smarthr_effective_shift_for_date(uuid, date) TO authenticated;
REVOKE ALL ON FUNCTION public.review_shift_swap(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_shift_swap(uuid, boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.assign_shift(uuid, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_shift(uuid, uuid, date) TO authenticated;

COMMIT;
