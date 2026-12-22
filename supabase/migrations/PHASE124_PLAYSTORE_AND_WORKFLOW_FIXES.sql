-- SmartHR Phase 124: Play Store Readiness & Workflow Fixes
-- Covers:
--   1. Shift Template Edit (`update_shift`) and Delete (`delete_shift`) RPCs
--   2. Manual Attendance Correction fixes:
--      - Allow absent-day entries even when an older date has an unclosed session
--      - Reject 'in'-only edit on open sessions (require 'out' or 'both')
--      - Add `admin_manual_correction_history` RPC for readable correction logs
--      - Also write summary records to `audit_events`
--   3. Self-service Attendance Correction fixes (`request_attendance_correction_v04`
--      & `review_attendance_correction_v04`):
--      - Reject future timestamps and duplicate pending session requests
--      - Support overnight `missing_out` punch times on selected_date + 1
--      - Prevent stale open sessions from falsely blocking `edit_both` approvals
--      - Enforce non-self review and overlap checks on `missing_out` approval
--   4. Align RLS policies (`attendance_sessions`, `leave_requests`,
--      `overtime_requests`, `employee_daily_wage`) cleanly with
--      `has_any_module_access`.
--
-- Idempotent and safe to run repeatedly in Supabase SQL Editor.

BEGIN;

-- =====================================================================
-- 1. Shift Template Edit & Delete RPCs
-- =====================================================================

CREATE OR REPLACE FUNCTION public.update_shift(
  p_id uuid,
  p_name text,
  p_start time without time zone,
  p_end time without time zone,
  p_grace integer DEFAULT 15
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_clean_name text := btrim(coalesce(p_name, ''));
BEGIN
  IF v_actor IS NULL OR NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF p_id IS NULL THEN
    RAISE EXCEPTION 'Shift template ID is required';
  END IF;

  IF length(v_clean_name) < 2 OR length(v_clean_name) > 80
     OR p_start IS NULL OR p_end IS NULL
     OR p_grace IS NULL OR p_grace NOT BETWEEN 0 AND 240 THEN
    RAISE EXCEPTION 'Invalid shift details (name 2-80 chars, grace 0-240 mins)';
  END IF;

  UPDATE public.shift_templates
     SET name = v_clean_name,
         start_time = p_start,
         end_time = p_end,
         grace_minutes = p_grace
   WHERE id = p_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shift template not found';
  END IF;

  INSERT INTO public.audit_events (actor_id, action, details)
  VALUES (
    v_actor,
    'shift_template_updated',
    pg_catalog.jsonb_build_object(
      'shift_id', p_id,
      'name', v_clean_name,
      'start_time', p_start,
      'end_time', p_end,
      'grace_minutes', p_grace
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_shift(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_name text;
BEGIN
  IF v_actor IS NULL OR NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF p_id IS NULL THEN
    RAISE EXCEPTION 'Shift template ID is required';
  END IF;

  SELECT name
    INTO v_name
    FROM public.shift_templates
   WHERE id = p_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shift template not found';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.employee_default_shifts WHERE shift_id = p_id
  ) THEN
    RAISE EXCEPTION 'Shift is assigned to employees as a recurring shift and cannot be deleted. Reassign those employees first.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.shift_assignments WHERE shift_id = p_id
  ) THEN
    RAISE EXCEPTION 'Shift is assigned to existing shift schedules and cannot be deleted.';
  END IF;

  BEGIN
    DELETE FROM public.shift_templates WHERE id = p_id;
  EXCEPTION
    WHEN foreign_key_violation THEN
      RAISE EXCEPTION 'Shift is assigned or referenced in shift history and cannot be deleted.';
  END;

  INSERT INTO public.audit_events (actor_id, action, details)
  VALUES (
    v_actor,
    'shift_template_deleted',
    pg_catalog.jsonb_build_object('shift_id', p_id, 'name', v_name)
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.update_shift(uuid, text, time without time zone, time without time zone, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_shift(uuid, text, time without time zone, time without time zone, integer) TO authenticated;

REVOKE ALL ON FUNCTION public.delete_shift(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_shift(uuid) TO authenticated;

-- =====================================================================
-- 2. Manual Attendance Correction (`admin_adjust_attendance` + History)
-- =====================================================================

CREATE OR REPLACE FUNCTION public.admin_adjust_attendance(
  p_employee_id uuid,
  p_session_id uuid,
  p_action text,
  p_clock_in timestamp with time zone,
  p_clock_out timestamp with time zone,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_existing public.attendance_sessions%ROWTYPE;
  v_in timestamptz;
  v_out timestamptz;
  v_id uuid;
BEGIN
  IF v_actor IS NULL OR NOT public.has_module_access('Attendance Management') THEN
    RAISE EXCEPTION 'Only authorized HR, Manager, or Super Admin can adjust attendance';
  END IF;

  IF p_employee_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles p WHERE p.id = p_employee_id AND p.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Active employee not found';
  END IF;

  IF p_reason IS NULL OR length(btrim(p_reason)) < 10 THEN
    RAISE EXCEPTION 'Reason must contain at least 10 characters';
  END IF;

  IF p_action NOT IN ('in', 'out', 'both') THEN
    RAISE EXCEPTION 'Invalid correction type';
  END IF;

  -- Serialize adjustments for the same employee to avoid concurrent overlap inserts.
  PERFORM pg_advisory_xact_lock(hashtextextended(p_employee_id::text, 0));

  IF p_session_id IS NULL THEN
    IF p_action <> 'both' OR p_clock_in IS NULL OR p_clock_out IS NULL THEN
      RAISE EXCEPTION 'Absent-day entry requires both punch times';
    END IF;
    v_in := p_clock_in;
    v_out := p_clock_out;
  ELSE
    SELECT *
      INTO v_existing
      FROM public.attendance_sessions
     WHERE id = p_session_id
       AND user_id = p_employee_id
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Attendance session not found';
    END IF;

    IF p_action = 'in' AND v_existing.clock_out IS NULL THEN
      RAISE EXCEPTION 'Cannot update only punch-in while punch-out is missing; select Correct Out Time or Correct Both Times';
    END IF;

    v_in := CASE WHEN p_action IN ('in', 'both') THEN p_clock_in ELSE v_existing.clock_in END;
    v_out := CASE WHEN p_action IN ('out', 'both') THEN p_clock_out ELSE v_existing.clock_out END;
  END IF;

  IF v_in IS NULL OR v_out IS NULL OR v_out <= v_in OR v_in > now() OR v_out > now() THEN
    RAISE EXCEPTION 'Valid punch-in and punch-out required; no future times';
  END IF;

  -- Check overlaps against closed sessions (`clock_out > v_in`), and only treat
  -- unclosed sessions (`clock_out IS NULL`) as overlapping when their clock_in
  -- fell within 24 hours before `v_in` so stale unclosed punches from earlier
  -- dates never block absent-day corrections.
  IF EXISTS (
    SELECT 1
      FROM public.attendance_sessions s
     WHERE s.user_id = p_employee_id
       AND (p_session_id IS NULL OR s.id <> p_session_id)
       AND s.clock_in < v_out
       AND (
         (s.clock_out IS NOT NULL AND s.clock_out > v_in)
         OR (s.clock_out IS NULL AND s.clock_in >= (v_in - interval '24 hours'))
       )
  ) THEN
    RAISE EXCEPTION 'Requested times overlap another session';
  END IF;

  IF p_session_id IS NULL THEN
    INSERT INTO public.attendance_sessions (user_id, clock_in, clock_out)
    VALUES (p_employee_id, v_in, v_out)
    RETURNING id INTO v_id;
  ELSE
    v_id := p_session_id;
    UPDATE public.attendance_sessions
       SET clock_in = v_in,
           clock_out = v_out
     WHERE id = v_id;
  END IF;

  INSERT INTO public.attendance_manual_change_history
    (employee_id, session_id, actor_id, action, old_clock_in, old_clock_out, new_clock_in, new_clock_out, reason)
  VALUES (
    p_employee_id,
    v_id,
    v_actor,
    p_action,
    CASE WHEN p_session_id IS NULL THEN NULL ELSE v_existing.clock_in END,
    CASE WHEN p_session_id IS NULL THEN NULL ELSE v_existing.clock_out END,
    v_in,
    v_out,
    btrim(p_reason)
  );

  INSERT INTO public.audit_events (actor_id, action, target_user_id, details)
  VALUES (
    v_actor,
    'attendance_manual_adjusted',
    p_employee_id,
    pg_catalog.jsonb_build_object(
      'session_id', v_id,
      'action', p_action,
      'old_clock_in', CASE WHEN p_session_id IS NULL THEN NULL ELSE v_existing.clock_in END,
      'old_clock_out', CASE WHEN p_session_id IS NULL THEN NULL ELSE v_existing.clock_out END,
      'new_clock_in', v_in,
      'new_clock_out', v_out,
      'reason', btrim(p_reason)
    )
  );

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_manual_correction_history(
  p_employee_id uuid DEFAULT NULL,
  p_limit integer DEFAULT 150
)
RETURNS TABLE (
  id text,
  employee_id uuid,
  employee_name text,
  session_id uuid,
  actor_id uuid,
  actor_name text,
  action text,
  old_clock_in timestamptz,
  old_clock_out timestamptz,
  new_clock_in timestamptz,
  new_clock_out timestamptz,
  reason text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_module_access('Attendance Management') THEN
    RAISE EXCEPTION 'Only authorized HR, Manager, or Super Admin can view manual correction history';
  END IF;

  RETURN QUERY
  SELECT
    coalesce(to_jsonb(h) ->> 'id', concat(h.employee_id::text, '_', coalesce(h.session_id::text, ''), '_', coalesce(h.new_clock_in::text, ''))) AS id,
    h.employee_id,
    coalesce(emp.full_name, 'Employee') AS employee_name,
    h.session_id,
    h.actor_id,
    coalesce(act.full_name, 'Admin') AS actor_name,
    h.action,
    h.old_clock_in,
    h.old_clock_out,
    h.new_clock_in,
    h.new_clock_out,
    h.reason,
    coalesce(
      (to_jsonb(h) ->> 'created_at')::timestamptz,
      (to_jsonb(h) ->> 'changed_at')::timestamptz,
      (to_jsonb(h) ->> 'adjusted_at')::timestamptz
    ) AS created_at
  FROM public.attendance_manual_change_history h
  LEFT JOIN public.profiles emp ON emp.id = h.employee_id
  LEFT JOIN public.profiles act ON act.id = h.actor_id
  WHERE (p_employee_id IS NULL OR h.employee_id = p_employee_id)
  ORDER BY created_at DESC NULLS LAST
  LIMIT least(greatest(coalesce(p_limit, 150), 1), 300);
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_manual_correction_history(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_manual_correction_history(uuid, integer) TO authenticated;

-- =====================================================================
-- 3. Employee Attendance Correction RPCs (`v04`)
-- =====================================================================

CREATE OR REPLACE FUNCTION public.request_attendance_correction_v04(
  p_session_id uuid,
  p_correction_type text,
  p_attendance_date date,
  p_punch_time timestamptz,
  p_in timestamptz,
  p_out timestamptz,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_role text;
  v_session public.attendance_sessions%ROWTYPE;
  v_request_id uuid;
  v_in timestamptz;
  v_out timestamptz;
  v_punch_ist_date date;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT p.role
    INTO v_role
    FROM public.profiles p
   WHERE p.id = v_user
     AND p.status = 'active'
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active account required';
  END IF;

  IF p_attendance_date IS NULL THEN
    RAISE EXCEPTION 'Attendance date is required';
  END IF;

  IF p_attendance_date > (now() AT TIME ZONE 'Asia/Kolkata')::date THEN
    RAISE EXCEPTION 'Future attendance corrections are not allowed';
  END IF;

  IF char_length(trim(coalesce(p_reason, ''))) NOT BETWEEN 10 AND 1000 THEN
    RAISE EXCEPTION 'Reason must be 10 to 1000 characters';
  END IF;

  IF p_correction_type NOT IN ('missing_in', 'missing_out', 'edit_both') THEN
    RAISE EXCEPTION 'Invalid correction type';
  END IF;

  IF p_correction_type = 'missing_in' THEN
    IF p_session_id IS NOT NULL OR p_punch_time IS NULL THEN
      RAISE EXCEPTION 'Missing Punch In requires a punch time and no session';
    END IF;

    IF p_punch_time > now() THEN
      RAISE EXCEPTION 'Future punch times are not allowed';
    END IF;

    IF (p_punch_time AT TIME ZONE 'Asia/Kolkata')::date <> p_attendance_date THEN
      RAISE EXCEPTION 'Punch time must match the selected attendance date';
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.attendance_sessions s
       WHERE s.user_id = v_user
         AND (s.clock_in AT TIME ZONE 'Asia/Kolkata')::date = p_attendance_date
    ) THEN
      RAISE EXCEPTION 'An attendance session already exists for this date';
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.attendance_corrections c
       WHERE c.employee_id = v_user
         AND c.correction_type = 'missing_in'
         AND c.requested_attendance_date = p_attendance_date
         AND c.status = 'pending'
    ) THEN
      RAISE EXCEPTION 'A Missing Punch In request is already pending for this date';
    END IF;

    v_in := p_punch_time;
    v_out := NULL;

  ELSIF p_correction_type = 'missing_out' THEN
    IF p_session_id IS NULL OR p_punch_time IS NULL THEN
      RAISE EXCEPTION 'Missing Punch Out requires an open session and punch time';
    END IF;

    IF p_punch_time > now() THEN
      RAISE EXCEPTION 'Future punch times are not allowed';
    END IF;

    SELECT *
      INTO v_session
      FROM public.attendance_sessions s
     WHERE s.id = p_session_id
       AND s.user_id = v_user
     FOR UPDATE;

    IF NOT FOUND OR v_session.clock_out IS NOT NULL THEN
      RAISE EXCEPTION 'Open attendance session not found';
    END IF;

    v_punch_ist_date := (p_punch_time AT TIME ZONE 'Asia/Kolkata')::date;

    IF (v_session.clock_in AT TIME ZONE 'Asia/Kolkata')::date <> p_attendance_date
       OR v_punch_ist_date NOT IN (p_attendance_date, (p_attendance_date + 1)) THEN
      RAISE EXCEPTION 'Session and punch time must match the selected date or overnight shift end';
    END IF;

    IF p_punch_time <= v_session.clock_in
       OR p_punch_time - v_session.clock_in > interval '24 hours' THEN
      RAISE EXCEPTION 'Invalid Punch Out time';
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.attendance_corrections c
       WHERE c.employee_id = v_user
         AND c.session_id = p_session_id
         AND c.correction_type = 'missing_out'
         AND c.status = 'pending'
    ) THEN
      RAISE EXCEPTION 'A Missing Punch Out request is already pending for this session';
    END IF;

    v_in := v_session.clock_in;
    v_out := p_punch_time;

  ELSE
    IF p_session_id IS NULL OR p_in IS NULL OR p_out IS NULL OR p_out <= p_in THEN
      RAISE EXCEPTION 'Select a completed session and valid corrected punch times';
    END IF;

    IF p_in > now() OR p_out > now() THEN
      RAISE EXCEPTION 'Future punch times are not allowed';
    END IF;

    IF p_out - p_in > interval '24 hours' THEN
      RAISE EXCEPTION 'Corrected attendance cannot exceed 24 hours';
    END IF;

    SELECT *
      INTO v_session
      FROM public.attendance_sessions s
     WHERE s.id = p_session_id
       AND s.user_id = v_user
     FOR UPDATE;

    IF NOT FOUND OR v_session.clock_out IS NULL THEN
      RAISE EXCEPTION 'Completed attendance session not found';
    END IF;

    IF (v_session.clock_in AT TIME ZONE 'Asia/Kolkata')::date <> p_attendance_date THEN
      RAISE EXCEPTION 'Session must match the selected attendance date';
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.attendance_corrections c
       WHERE c.employee_id = v_user
         AND c.session_id = p_session_id
         AND c.correction_type = 'edit_both'
         AND c.status = 'pending'
    ) THEN
      RAISE EXCEPTION 'A correction request is already pending for this session';
    END IF;

    v_in := p_in;
    v_out := p_out;
  END IF;

  INSERT INTO public.attendance_corrections (
    session_id,
    employee_id,
    requested_clock_in,
    requested_clock_out,
    reason,
    status,
    correction_type,
    requested_attendance_date,
    requested_punch_time
  )
  VALUES (
    p_session_id,
    v_user,
    v_in,
    v_out,
    trim(p_reason),
    'pending',
    p_correction_type,
    p_attendance_date,
    p_punch_time
  )
  RETURNING id INTO v_request_id;

  RETURN v_request_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_attendance_correction_v04(
  p_request_id uuid,
  p_approve boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_request public.attendance_corrections%ROWTYPE;
  v_session public.attendance_sessions%ROWTYPE;
  v_new_session uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF NOT public.has_module_access('Attendance Management') THEN
    RAISE EXCEPTION 'You are not authorized to review attendance corrections';
  END IF;

  SELECT *
    INTO v_request
    FROM public.attendance_corrections c
   WHERE c.id = p_request_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Correction request not found';
  END IF;

  IF v_request.employee_id = v_user THEN
    RAISE EXCEPTION 'You cannot review your own attendance correction request';
  END IF;

  IF v_request.status <> 'pending' THEN
    RAISE EXCEPTION 'Only pending requests can be reviewed';
  END IF;

  IF p_approve THEN
    IF v_request.correction_type = 'missing_in' THEN
      IF v_request.requested_clock_in > now() THEN
        RAISE EXCEPTION 'Future punch times are not allowed';
      END IF;

      IF EXISTS (
        SELECT 1
          FROM public.attendance_sessions s
         WHERE s.user_id = v_request.employee_id
           AND (s.clock_in AT TIME ZONE 'Asia/Kolkata')::date =
               v_request.requested_attendance_date
      ) THEN
        RAISE EXCEPTION 'An attendance session already exists for this date';
      END IF;

      IF EXISTS (
        SELECT 1
          FROM public.attendance_sessions s
         WHERE s.user_id = v_request.employee_id
           AND s.clock_out IS NULL
      ) THEN
        RAISE EXCEPTION 'Employee already has an open attendance session';
      END IF;

      INSERT INTO public.attendance_sessions (user_id, clock_in)
      VALUES (v_request.employee_id, v_request.requested_clock_in)
      RETURNING id INTO v_new_session;

      UPDATE public.attendance_corrections
         SET session_id = v_new_session
       WHERE id = p_request_id;

    ELSIF v_request.correction_type = 'missing_out' THEN
      IF v_request.requested_clock_out > now() THEN
        RAISE EXCEPTION 'Future punch times are not allowed';
      END IF;

      SELECT *
        INTO v_session
        FROM public.attendance_sessions s
       WHERE s.id = v_request.session_id
         AND s.user_id = v_request.employee_id
         AND s.clock_out IS NULL
       FOR UPDATE;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Open attendance session no longer exists';
      END IF;

      IF EXISTS (
        SELECT 1
          FROM public.attendance_sessions s
         WHERE s.user_id = v_request.employee_id
           AND s.id <> v_request.session_id
           AND s.clock_in < v_request.requested_clock_out
           AND (
             (s.clock_out IS NOT NULL AND s.clock_out > v_session.clock_in)
             OR (s.clock_out IS NULL AND s.clock_in >= (v_session.clock_in - interval '24 hours'))
           )
      ) THEN
        RAISE EXCEPTION 'Requested times overlap another attendance session';
      END IF;

      UPDATE public.attendance_sessions
         SET clock_out = v_request.requested_clock_out
       WHERE id = v_request.session_id;

    ELSE
      IF v_request.requested_clock_in > now() OR v_request.requested_clock_out > now() THEN
        RAISE EXCEPTION 'Future punch times are not allowed';
      END IF;

      IF EXISTS (
        SELECT 1
          FROM public.attendance_sessions s
         WHERE s.user_id = v_request.employee_id
           AND s.id <> v_request.session_id
           AND s.clock_in < v_request.requested_clock_out
           AND (
             (s.clock_out IS NOT NULL AND s.clock_out > v_request.requested_clock_in)
             OR (s.clock_out IS NULL AND s.clock_in >= (v_request.requested_clock_in - interval '24 hours'))
           )
      ) THEN
        RAISE EXCEPTION 'Requested times overlap another attendance session';
      END IF;

      UPDATE public.attendance_sessions
         SET clock_in = v_request.requested_clock_in,
             clock_out = v_request.requested_clock_out
       WHERE id = v_request.session_id
         AND user_id = v_request.employee_id;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Attendance session no longer exists';
      END IF;
    END IF;
  END IF;

  UPDATE public.attendance_corrections
     SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
         reviewed_by = v_user,
         reviewed_at = now()
   WHERE id = p_request_id;

  INSERT INTO public.audit_events (
    actor_id,
    action,
    target_user_id,
    details
  )
  VALUES (
    v_user,
    CASE WHEN p_approve THEN 'attendance_correction_approved'
         ELSE 'attendance_correction_rejected' END,
    v_request.employee_id,
    jsonb_build_object(
      'request_id', p_request_id,
      'correction_type', v_request.correction_type,
      'attendance_date', v_request.requested_attendance_date,
      'session_id', coalesce(v_new_session, v_request.session_id),
      'reason', v_request.reason
    )
  );
END;
$function$;

-- =====================================================================
-- 4. RLS Read Policy Alignment for Reports / Attendance / OT / Leave / Daily Wage
-- =====================================================================

DO $$
BEGIN
  IF to_regclass('public.attendance_sessions') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS attendance_hr_read ON public.attendance_sessions';
    EXECUTE $pol$
      CREATE POLICY attendance_hr_read ON public.attendance_sessions FOR SELECT TO authenticated
      USING (user_id = (SELECT auth.uid()) OR public.is_hr_admin())
    $pol$;
  END IF;

  IF to_regclass('public.leave_requests') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS leave_read ON public.leave_requests';
    EXECUTE $pol$
      CREATE POLICY leave_read ON public.leave_requests FOR SELECT TO authenticated
      USING (
        employee_id = (SELECT auth.uid())
        OR public.has_any_module_access(ARRAY['Leave', 'Attendance Management', 'Reports', 'Payroll'])
      )
    $pol$;
  END IF;

  IF to_regclass('public.overtime_requests') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS overtime_read ON public.overtime_requests';
    EXECUTE $pol$
      CREATE POLICY overtime_read ON public.overtime_requests FOR SELECT TO authenticated
      USING (
        employee_id = (SELECT auth.uid())
        OR public.has_any_module_access(ARRAY['OT', 'Comp Off', 'Attendance Management', 'Reports', 'Payroll'])
      )
    $pol$;
  END IF;

  IF to_regclass('public.employee_daily_wage') IS NOT NULL THEN
    EXECUTE 'ALTER TABLE public.employee_daily_wage ENABLE ROW LEVEL SECURITY';
    EXECUTE 'REVOKE ALL ON public.employee_daily_wage FROM anon, authenticated';
    EXECUTE 'GRANT SELECT ON public.employee_daily_wage TO authenticated';
    EXECUTE 'DROP POLICY IF EXISTS employee_daily_wage_read ON public.employee_daily_wage';
    EXECUTE $pol$
      CREATE POLICY employee_daily_wage_read ON public.employee_daily_wage FOR SELECT TO authenticated
      USING (
        employee_id = (SELECT auth.uid())
        OR public.has_any_module_access(ARRAY['Payroll', 'Reports'])
      )
    $pol$;
  END IF;
END $$;

COMMIT;
