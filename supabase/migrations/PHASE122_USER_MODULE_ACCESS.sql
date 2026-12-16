-- Phase 122: Per-user selectable access options (modules) for HR and Manager accounts.
-- Enables Super Admin to customize which modules an HR or Manager can see and manage
-- in both the SmartHr app and Supabase database functions / RLS policies.

BEGIN;

CREATE TABLE IF NOT EXISTS public.user_module_permissions (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  modules text[] NOT NULL DEFAULT '{}'::text[],
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.user_module_permissions ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.user_module_permissions FROM anon, authenticated;
GRANT SELECT ON public.user_module_permissions TO authenticated;

DROP POLICY IF EXISTS user_module_permissions_read_self_or_admin ON public.user_module_permissions;
CREATE POLICY user_module_permissions_read_self_or_admin
ON public.user_module_permissions
FOR SELECT
TO authenticated
USING (
  user_id = (SELECT auth.uid())
  OR public.is_super_admin()
);

CREATE OR REPLACE FUNCTION public.smarthr_default_modules_for_role(p_role text)
RETURNS text[]
LANGUAGE sql
IMMUTABLE
SET search_path TO ''
AS $function$
  SELECT CASE lower(coalesce(p_role, ''))
    WHEN 'super_admin' THEN ARRAY[
      'User Approvals','Employees','Organization','Attendance Management',
      'Leave','Comp Off','OT','Timesheets','Holidays','Payroll','Shifts',
      'Reports','Audit Logs','HR Letters','Helpdesk','Announcements & Events'
    ]::text[]
    WHEN 'hr' THEN ARRAY[
      'Employees','Organization','Attendance Management',
      'Leave','Comp Off','OT','Timesheets','Holidays','Payroll','Shifts',
      'Reports','HR Letters','Helpdesk','Announcements & Events'
    ]::text[]
    WHEN 'manager' THEN ARRAY[
      'Attendance Management','Leave','OT','Timesheets',
      'Holidays','Reports','Announcements & Events'
    ]::text[]
    ELSE ARRAY[
      'Attendance Management','Leave','OT','Timesheets',
      'Holidays','Payslips','Profile','My HR Letters','Helpdesk','Announcements & Events'
    ]::text[]
  END;
$function$;

CREATE OR REPLACE FUNCTION public.has_module_access(p_module text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_role text;
  v_custom text[];
BEGIN
  IF v_uid IS NULL OR p_module IS NULL THEN
    RETURN false;
  END IF;

  SELECT p.role INTO v_role
  FROM public.profiles p
  WHERE p.id = v_uid AND p.status = 'active';

  IF v_role IS NULL THEN
    RETURN false;
  END IF;

  IF v_role = 'super_admin' THEN
    RETURN true;
  END IF;

  -- Admin-only security modules can never be delegated via custom module access.
  IF p_module IN ('User Approvals', 'Audit Logs') THEN
    RETURN false;
  END IF;

  IF v_role NOT IN ('hr', 'manager') THEN
    RETURN false;
  END IF;

  SELECT ump.modules INTO v_custom
  FROM public.user_module_permissions ump
  WHERE ump.user_id = v_uid;

  IF FOUND THEN
    RETURN p_module = ANY(coalesce(v_custom, '{}'::text[]));
  END IF;

  -- Legacy default without custom overrides:
  -- HR has default HR modules; Manager keeps employee-level backend safety until granted.
  IF v_role = 'hr' THEN
    RETURN p_module = ANY(public.smarthr_default_modules_for_role('hr'));
  END IF;

  RETURN false;
END;
$function$;

CREATE OR REPLACE FUNCTION public.has_any_module_access(p_modules text[])
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM unnest(coalesce(p_modules, '{}'::text[])) AS m
    WHERE public.has_module_access(m)
  );
$function$;

CREATE OR REPLACE FUNCTION public.get_my_modules()
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_role text;
  v_custom text[];
BEGIN
  IF v_uid IS NULL THEN
    RETURN NULL;
  END IF;

  SELECT p.role INTO v_role
  FROM public.profiles p
  WHERE p.id = v_uid AND p.status = 'active';

  IF v_role IS NULL THEN
    RETURN '{}'::text[];
  END IF;

  IF v_role = 'super_admin' THEN
    RETURN public.smarthr_default_modules_for_role('super_admin');
  END IF;

  SELECT ump.modules INTO v_custom
  FROM public.user_module_permissions ump
  WHERE ump.user_id = v_uid;

  IF FOUND THEN
    RETURN coalesce(v_custom, '{}'::text[]);
  END IF;

  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_user_modules()
RETURNS TABLE(user_id uuid, modules text[])
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Only active Super Admin can view user module permissions';
  END IF;
  RETURN QUERY
  SELECT ump.user_id, ump.modules
  FROM public.user_module_permissions ump;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_user_modules(
  p_user_id uuid,
  p_modules text[] DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_allowed text[] := ARRAY[
    'Employees','Organization','Attendance Management','Leave','Comp Off',
    'OT','Timesheets','Holidays','Payroll','Shifts','Reports','HR Letters',
    'Helpdesk','Announcements & Events','Payslips','Profile','My HR Letters'
  ]::text[];
  v_clean text[];
BEGIN
  IF NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Only active Super Admin can assign user modules';
  END IF;

  IF p_user_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;

  IF p_modules IS NULL THEN
    DELETE FROM public.user_module_permissions WHERE user_id = p_user_id;
  ELSE
    SELECT coalesce(array_agg(DISTINCT m ORDER BY m), '{}'::text[])
    INTO v_clean
    FROM unnest(p_modules) AS m
    WHERE m = ANY(v_allowed);

    INSERT INTO public.user_module_permissions(user_id, modules, updated_by, updated_at)
    VALUES (p_user_id, v_clean, (SELECT auth.uid()), now())
    ON CONFLICT (user_id) DO UPDATE
      SET modules = excluded.modules,
          updated_by = excluded.updated_by,
          updated_at = now();
  END IF;

  INSERT INTO public.audit_events(actor_id, action, target_user_id, details)
  VALUES (
    (SELECT auth.uid()),
    'user_module_permissions_saved',
    p_user_id,
    pg_catalog.jsonb_build_object('modules', coalesce(v_clean, NULL))
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.smarthr_default_modules_for_role(text),
  public.has_module_access(text),
  public.has_any_module_access(text[]),
  public.get_my_modules(),
  public.admin_list_user_modules(),
  public.admin_set_user_modules(uuid, text[]) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.smarthr_default_modules_for_role(text),
  public.has_module_access(text),
  public.has_any_module_access(text[]),
  public.get_my_modules(),
  public.admin_list_user_modules(),
  public.admin_set_user_modules(uuid, text[]) TO authenticated;

-- Update shared authorization helper functions so Payroll remains strictly Payroll-scoped,
-- while each operational domain enforces its corresponding selectable module permission.

CREATE OR REPLACE FUNCTION public.has_hr_role()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT public.has_module_access('Payroll');
$function$;

CREATE OR REPLACE FUNCTION public.is_hr_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT public.has_any_module_access(ARRAY['Attendance Management', 'Reports', 'Payroll']);
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_is_hr_reviewer()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT public.has_module_access('Employees');
$function$;

CREATE OR REPLACE FUNCTION public.hr_letters_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT public.has_module_access('HR Letters');
$function$;

-- Leave approvals -> 'Leave'
CREATE OR REPLACE FUNCTION public.review_leave(p_id uuid, p_approve boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Leave') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  UPDATE public.leave_requests
  SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
      reviewed_by = auth.uid(),
      reviewed_at = now()
  WHERE id = p_id AND status = 'pending' AND employee_id <> auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Request unavailable or already reviewed';
  END IF;
END;
$function$;

-- OT approvals -> 'OT'
CREATE OR REPLACE FUNCTION public.review_overtime(p_id uuid, p_approve boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('OT') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  UPDATE public.overtime_requests
  SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
      reviewer_id = auth.uid(),
      reviewed_at = now()
  WHERE id = p_id AND status = 'pending' AND employee_id <> auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Request not available';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_overtime_with_settlement(
  p_id uuid,
  p_approve boolean,
  p_settlement_type text DEFAULT 'none',
  p_comp_off_credit_days numeric DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_settlement text;
  v_credit numeric(5,2);
BEGIN
  IF NOT public.has_module_access('OT') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF p_approve THEN
    v_settlement := lower(coalesce(nullif(trim(p_settlement_type), ''), 'none'));
    IF v_settlement NOT IN ('none', 'comp_off') THEN
      RAISE EXCEPTION 'Invalid OT settlement type';
    END IF;
    IF v_settlement = 'comp_off' THEN
      IF p_comp_off_credit_days IS NULL
         OR p_comp_off_credit_days NOT IN (0.5, 1.0) THEN
        RAISE EXCEPTION 'Select 0.5 or 1.0 Comp Off day before approval';
      END IF;
      v_credit := round(p_comp_off_credit_days, 2);
    ELSE
      v_credit := NULL;
    END IF;
  ELSE
    v_settlement := NULL;
    v_credit := NULL;
  END IF;

  UPDATE public.overtime_requests
  SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
      reviewer_id = auth.uid(),
      reviewed_at = now(),
      settlement_type = v_settlement,
      comp_off_credit_days = v_credit
  WHERE id = p_id
    AND status = 'pending'
    AND employee_id <> auth.uid();

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Request not available';
  END IF;
END;
$function$;

-- Attendance Management actions -> 'Attendance Management' (Exceptions also allowed for 'Reports')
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
  IF p_action NOT IN ('in','out','both') THEN
    RAISE EXCEPTION 'Invalid correction type';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_employee_id::text, 0));
  IF p_session_id IS NULL THEN
    IF p_action <> 'both' OR p_clock_in IS NULL OR p_clock_out IS NULL THEN
      RAISE EXCEPTION 'Absent-day entry requires both punch times';
    END IF;
    v_in := p_clock_in;
    v_out := p_clock_out;
  ELSE
    SELECT * INTO v_existing FROM public.attendance_sessions
    WHERE id = p_session_id AND user_id = p_employee_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Attendance session not found'; END IF;
    v_in := CASE WHEN p_action IN ('in','both') THEN p_clock_in ELSE v_existing.clock_in END;
    v_out := CASE WHEN p_action IN ('out','both') THEN p_clock_out ELSE v_existing.clock_out END;
  END IF;
  IF v_in IS NULL OR v_out IS NULL OR v_out <= v_in OR v_in > now() OR v_out > now() THEN
    RAISE EXCEPTION 'Valid punch-in and punch-out required; no future times';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.attendance_sessions s
    WHERE s.user_id = p_employee_id AND (p_session_id IS NULL OR s.id <> p_session_id)
      AND s.clock_in < v_out AND COALESCE(s.clock_out, 'infinity'::timestamptz) > v_in
  ) THEN
    RAISE EXCEPTION 'Requested times overlap another session';
  END IF;
  IF p_session_id IS NULL THEN
    INSERT INTO public.attendance_sessions (user_id, clock_in, clock_out)
    VALUES (p_employee_id, v_in, v_out) RETURNING id INTO v_id;
  ELSE
    v_id := p_session_id;
    UPDATE public.attendance_sessions SET clock_in = v_in, clock_out = v_out WHERE id = v_id;
  END IF;
  INSERT INTO public.attendance_manual_change_history
    (employee_id,session_id,actor_id,action,old_clock_in,old_clock_out,new_clock_in,new_clock_out,reason)
  VALUES (
    p_employee_id, v_id, v_actor, p_action,
    CASE WHEN p_session_id IS NULL THEN NULL ELSE v_existing.clock_in END,
    CASE WHEN p_session_id IS NULL THEN NULL ELSE v_existing.clock_out END,
    v_in, v_out, btrim(p_reason)
  );
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_manual_punch_out(
  p_employee_id uuid,
  p_session_id uuid,
  p_clock_out timestamp with time zone,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_session public.attendance_sessions%ROWTYPE;
BEGIN
  IF v_actor IS NULL OR NOT public.has_module_access('Attendance Management') THEN
    RAISE EXCEPTION 'Only authorized HR, Manager, or Super Admin can manually correct attendance';
  END IF;
  IF p_reason IS NULL OR length(btrim(p_reason)) < 10 THEN
    RAISE EXCEPTION 'Reason must have at least 10 characters';
  END IF;
  IF p_clock_out IS NULL OR p_clock_out > now() THEN
    RAISE EXCEPTION 'Invalid or future punch-out time';
  END IF;
  SELECT * INTO v_session FROM public.attendance_sessions
  WHERE id = p_session_id AND user_id = p_employee_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee session not found'; END IF;
  IF v_session.clock_out IS NOT NULL THEN RAISE EXCEPTION 'Session already has a punch-out'; END IF;
  IF p_clock_out <= v_session.clock_in THEN RAISE EXCEPTION 'Punch-out must follow punch-in'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.attendance_sessions s
    WHERE s.user_id = p_employee_id AND s.id <> p_session_id
      AND s.clock_in < p_clock_out
      AND COALESCE(s.clock_out, 'infinity'::timestamptz) > v_session.clock_in
  ) THEN RAISE EXCEPTION 'Manual punch-out overlaps another session'; END IF;
  INSERT INTO public.attendance_manual_adjustment_audit
    (employee_id, session_id, actor_id, old_clock_in, old_clock_out, new_clock_out, reason)
  VALUES (p_employee_id, p_session_id, v_actor, v_session.clock_in, v_session.clock_out, p_clock_out, btrim(p_reason));
  UPDATE public.attendance_sessions SET clock_out = p_clock_out WHERE id = p_session_id;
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

  IF v_request.status <> 'pending' THEN
    RAISE EXCEPTION 'Only pending requests can be reviewed';
  END IF;

  IF p_approve THEN
    IF v_request.correction_type = 'missing_in' THEN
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
      UPDATE public.attendance_sessions
         SET clock_out = v_request.requested_clock_out
       WHERE id = v_request.session_id
         AND user_id = v_request.employee_id
         AND clock_out IS NULL;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Open attendance session no longer exists';
      END IF;

    ELSE
      IF EXISTS (
        SELECT 1
          FROM public.attendance_sessions s
         WHERE s.user_id = v_request.employee_id
           AND s.id <> v_request.session_id
           AND s.clock_in < v_request.requested_clock_out
           AND coalesce(s.clock_out, 'infinity'::timestamptz) >
               v_request.requested_clock_in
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

CREATE OR REPLACE FUNCTION public.hr_review_attendance_exception(
  p_employee_id uuid,
  p_work_date date,
  p_decision text,
  p_note text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Attendance Management', 'Reports']) THEN
    RAISE EXCEPTION 'HR/Admin role required';
  END IF;
  IF p_employee_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.profiles WHERE id = p_employee_id
  ) THEN RAISE EXCEPTION 'Employee not found'; END IF;
  IF p_work_date IS NULL OR p_work_date > current_date THEN
    RAISE EXCEPTION 'Invalid review date'; END IF;
  IF p_decision NOT IN ('approved','rejected') THEN
    RAISE EXCEPTION 'Invalid decision'; END IF;
  IF char_length(trim(coalesce(p_note,''))) NOT BETWEEN 5 AND 500 THEN
    RAISE EXCEPTION 'Review note must be 5-500 characters'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.shift_assignments
    WHERE employee_id = p_employee_id AND work_date = p_work_date
  ) THEN RAISE EXCEPTION 'No assigned shift for review date'; END IF;
  INSERT INTO public.attendance_exception_reviews
    (employee_id, work_date, decision, note, reviewed_by, reviewed_at)
  VALUES (p_employee_id, p_work_date, p_decision, trim(p_note), auth.uid(), now())
  ON CONFLICT (employee_id, work_date) DO UPDATE SET
    decision = excluded.decision,
    note = excluded.note,
    reviewed_by = excluded.reviewed_by,
    reviewed_at = now();
END;
$function$;

-- Shifts -> 'Shifts'
CREATE OR REPLACE FUNCTION public.create_shift(
  p_name text,
  p_start time without time zone,
  p_end time without time zone,
  p_grace integer DEFAULT 0
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE v_id uuid;
BEGIN
  IF NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF length(trim(coalesce(p_name,''))) < 2 OR p_start IS NULL OR p_end IS NULL OR p_grace NOT BETWEEN 0 AND 240 THEN
    RAISE EXCEPTION 'Invalid shift';
  END IF;
  INSERT INTO public.shift_templates(name, start_time, end_time, grace_minutes)
  VALUES(trim(p_name), p_start, p_end, p_grace) RETURNING id INTO v_id;
  RETURN v_id;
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
    SET shift_id = excluded.shift_id, assigned_at = now();
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_employee_default_shift(
  p_employee uuid,
  p_shift uuid,
  p_effective_from date
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Shifts') THEN
    RAISE EXCEPTION 'HR/Admin required';
  END IF;
  IF p_effective_from IS NULL OR p_shift IS NULL OR NOT EXISTS(SELECT 1 FROM public.shift_templates WHERE id = p_shift) THEN
    RAISE EXCEPTION 'Invalid shift';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id = p_employee AND status = 'active') THEN
    RAISE EXCEPTION 'Employee inactive';
  END IF;
  INSERT INTO public.employee_default_shifts(employee_id, shift_id, effective_from, changed_by)
  VALUES(p_employee, p_shift, p_effective_from, auth.uid())
  ON CONFLICT(employee_id) DO UPDATE
    SET shift_id = excluded.shift_id,
        effective_from = excluded.effective_from,
        changed_by = auth.uid(),
        changed_at = now();
  INSERT INTO public.employee_default_shift_history(employee_id, shift_id, effective_from, changed_by)
  VALUES(p_employee, p_shift, p_effective_from, auth.uid());
  INSERT INTO public.audit_events(actor_id, action, target_user_id, details)
  VALUES(auth.uid(), 'default_shift_changed', p_employee,
    jsonb_build_object('shift_id', p_shift, 'effective_from', p_effective_from));
END;
$function$;

-- Employees management -> 'Employees'
CREATE OR REPLACE FUNCTION public.hr_save_employee_assignment(
  p_user_id uuid,
  p_employee_code text,
  p_joining_date date,
  p_employment_status text,
  p_branch_id uuid,
  p_department_id uuid,
  p_designation_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE v_code text := nullif(btrim(p_employee_code), '');
BEGIN
  IF NOT public.has_module_access('Employees') THEN
    RAISE EXCEPTION 'HR/Admin access required';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
    RAISE EXCEPTION 'Employee profile not found';
  END IF;
  IF v_code IS NOT NULL AND length(v_code) NOT BETWEEN 2 AND 32 THEN
    RAISE EXCEPTION 'Employee code must be 2-32 characters';
  END IF;
  IF p_employment_status IS NULL OR p_employment_status NOT IN
    ('onboarding','active','on_leave','resigned','terminated') THEN
    RAISE EXCEPTION 'Invalid employment status';
  END IF;
  IF p_branch_id IS NOT NULL AND NOT EXISTS
    (SELECT 1 FROM public.branches WHERE id = p_branch_id AND active) THEN
    RAISE EXCEPTION 'Branch is not active or does not exist';
  END IF;
  IF p_department_id IS NOT NULL AND NOT EXISTS
    (SELECT 1 FROM public.departments WHERE id = p_department_id AND active) THEN
    RAISE EXCEPTION 'Department is not active or does not exist';
  END IF;
  IF p_designation_id IS NOT NULL AND NOT EXISTS
    (SELECT 1 FROM public.designations WHERE id = p_designation_id AND active) THEN
    RAISE EXCEPTION 'Designation is not active or does not exist';
  END IF;
  INSERT INTO public.employee_records(
    user_id, employee_code, joining_date, employment_status,
    branch_id, department_id, designation_id, updated_at
  ) VALUES (
    p_user_id, v_code, p_joining_date, p_employment_status,
    p_branch_id, p_department_id, p_designation_id, now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    employee_code = excluded.employee_code,
    joining_date = excluded.joining_date,
    employment_status = excluded.employment_status,
    branch_id = excluded.branch_id,
    department_id = excluded.department_id,
    designation_id = excluded.designation_id,
    updated_at = now();
  INSERT INTO public.audit_events(actor_id, action, target_user_id, details)
  VALUES ((SELECT auth.uid()), 'employee_assignment_saved', p_user_id,
    pg_catalog.jsonb_build_object(
      'employment_status', p_employment_status,
      'branch_id', p_branch_id,
      'department_id', p_department_id,
      'designation_id', p_designation_id
    ));
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_set_employee_weekly_off(
  p_employee_id uuid,
  p_weekdays integer[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Employees') THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  IF p_employee_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles WHERE id = p_employee_id
  ) THEN RAISE EXCEPTION 'Employee not found'; END IF;
  IF p_weekdays IS NULL OR array_position(p_weekdays, NULL) IS NOT NULL
     OR NOT (p_weekdays <@ ARRAY[1,2,3,4,5,6,7]::integer[])
     OR cardinality(p_weekdays) > 7 THEN
    RAISE EXCEPTION 'Weekdays must be numbers 1 to 7';
  END IF;
  INSERT INTO public.employee_weekly_off(employee_id, weekdays, updated_at, updated_by)
  VALUES(
    p_employee_id,
    coalesce((SELECT array_agg(DISTINCT d ORDER BY d) FROM unnest(p_weekdays) d), '{}'::integer[]),
    now(),
    auth.uid()
  )
  ON CONFLICT(employee_id) DO UPDATE SET
    weekdays = excluded.weekdays,
    updated_at = now(),
    updated_by = auth.uid();
  INSERT INTO public.audit_events(actor_id, action, target_user_id, details)
  VALUES(auth.uid(), 'employee_weekly_off_saved', p_employee_id,
    pg_catalog.jsonb_build_object('weekdays', p_weekdays));
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_set_employee_dob(p_user_id uuid, p_dob date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Employees') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_dob IS NULL OR p_dob > current_date OR p_dob < DATE '1900-01-01' THEN
    RAISE EXCEPTION 'Invalid date of birth';
  END IF;
  UPDATE public.employee_records SET date_of_birth = p_dob WHERE user_id = p_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee record not found'; END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_update_employee_bank_details(
  p_user_id uuid,
  p_bank_name text,
  p_bank_holder text,
  p_bank_account text,
  p_bank_ifsc text,
  p_bank_branch text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Employees') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employee_records WHERE user_id = p_user_id) THEN
    RAISE EXCEPTION 'Employee record not found';
  END IF;
  IF nullif(btrim(p_bank_account),'') IS NOT NULL
     AND btrim(p_bank_account) !~ '^[0-9]{6,20}$' THEN
    RAISE EXCEPTION 'Bank account must contain 6 to 20 digits';
  END IF;
  IF nullif(btrim(p_bank_ifsc),'') IS NOT NULL
     AND upper(btrim(p_bank_ifsc)) !~ '^[A-Z]{4}0[A-Z0-9]{6}$' THEN
    RAISE EXCEPTION 'Invalid IFSC';
  END IF;
  INSERT INTO public.employee_self_service_details(user_id) VALUES (p_user_id)
  ON CONFLICT(user_id) DO NOTHING;
  UPDATE public.employee_self_service_details SET
    bank_name = nullif(btrim(p_bank_name),''),
    bank_holder = nullif(btrim(p_bank_holder),''),
    bank_account = nullif(btrim(p_bank_account),''),
    bank_ifsc = nullif(upper(btrim(p_bank_ifsc)),''),
    bank_branch = nullif(btrim(p_bank_branch),''),
    updated_at = now()
  WHERE user_id = p_user_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_update_employee_personal_details(
  p_user_id uuid,
  p_phone text,
  p_address text,
  p_aadhaar text,
  p_pan text,
  p_pf_number text,
  p_esi_number text,
  p_insurance_number text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Employees') THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_aadhaar <> '' AND p_aadhaar !~ '^[0-9]{12}$' THEN RAISE EXCEPTION 'Invalid Aadhaar'; END IF;
  IF p_pan <> '' AND upper(p_pan) !~ '^[A-Z]{5}[0-9]{4}[A-Z]$' THEN RAISE EXCEPTION 'Invalid PAN'; END IF;
  UPDATE public.employee_records
  SET phone = nullif(btrim(p_phone),''),
      address = nullif(btrim(p_address),'')
  WHERE user_id = p_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee record not found'; END IF;
  INSERT INTO public.employee_self_service_details(user_id) VALUES(p_user_id)
  ON CONFLICT(user_id) DO NOTHING;
  UPDATE public.employee_self_service_details SET
    aadhaar = nullif(btrim(p_aadhaar),''),
    pan = nullif(upper(btrim(p_pan)),''),
    pf_number = nullif(btrim(p_pf_number),''),
    esi_number = nullif(btrim(p_esi_number),''),
    insurance_number = nullif(btrim(p_insurance_number),''),
    updated_at = now()
  WHERE user_id = p_user_id;
END;
$function$;

-- Holidays -> 'Holidays'
CREATE OR REPLACE FUNCTION public.save_holiday(
  p_date date,
  p_title text,
  p_branch_id uuid DEFAULT NULL::uuid,
  p_optional boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE v_id uuid;
BEGIN
  IF NOT public.has_module_access('Holidays') THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  IF p_date IS NULL OR length(btrim(coalesce(p_title,''))) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Invalid holiday details';
  END IF;
  IF p_branch_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.branches WHERE id = p_branch_id AND active) THEN
    RAISE EXCEPTION 'Branch not found or inactive';
  END IF;
  INSERT INTO public.holidays(holiday_date, title, branch_id, is_optional, created_by)
  VALUES(p_date, btrim(p_title), p_branch_id, p_optional, auth.uid()) RETURNING id INTO v_id;
  INSERT INTO public.audit_events(actor_id, action, details)
  VALUES(auth.uid(), 'holiday_created',
    jsonb_build_object('holiday_id', v_id, 'date', p_date, 'branch_id', p_branch_id));
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.remove_holiday(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Holidays') THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  DELETE FROM public.holidays WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Holiday not found'; END IF;
  INSERT INTO public.audit_events(actor_id, action, details)
  VALUES(auth.uid(), 'holiday_deleted', jsonb_build_object('holiday_id', p_id));
END;
$function$;

-- Organization -> 'Organization'
CREATE OR REPLACE FUNCTION public.hr_save_organization_unit(
  p_kind text,
  p_id uuid,
  p_name text,
  p_active boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE v_id uuid; v_name text := nullif(btrim(p_name), '');
BEGIN
  IF NOT public.has_module_access('Organization') THEN
    RAISE EXCEPTION 'HR/Admin access required';
  END IF;
  IF p_kind NOT IN ('branches','departments','designations') THEN
    RAISE EXCEPTION 'Invalid organization unit';
  END IF;
  IF v_name IS NULL OR length(v_name) > 100 THEN
    RAISE EXCEPTION 'Name must be 1-100 characters';
  END IF;
  IF p_active IS NULL THEN RAISE EXCEPTION 'Active status is required'; END IF;
  IF p_kind = 'branches' THEN
    IF p_id IS NULL THEN
      INSERT INTO public.branches(name,active) VALUES(v_name,p_active) RETURNING id INTO v_id;
    ELSE
      UPDATE public.branches SET name=v_name,active=p_active WHERE id=p_id RETURNING id INTO v_id;
    END IF;
  ELSIF p_kind = 'departments' THEN
    IF p_id IS NULL THEN
      INSERT INTO public.departments(name,active) VALUES(v_name,p_active) RETURNING id INTO v_id;
    ELSE
      UPDATE public.departments SET name=v_name,active=p_active WHERE id=p_id RETURNING id INTO v_id;
    END IF;
  ELSE
    IF p_id IS NULL THEN
      INSERT INTO public.designations(name,active) VALUES(v_name,p_active) RETURNING id INTO v_id;
    ELSE
      UPDATE public.designations SET name=v_name,active=p_active WHERE id=p_id RETURNING id INTO v_id;
    END IF;
  END IF;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Organization unit not found'; END IF;
  INSERT INTO public.audit_events(actor_id,action,details)
  VALUES(auth.uid(),'organization_unit_saved',
    pg_catalog.jsonb_build_object('kind',p_kind,'id',v_id,'active',p_active));
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_save_branch_geofence(
  p_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_radius_m integer
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF NOT public.has_module_access('Organization') THEN
    RAISE EXCEPTION 'You are not allowed to change branch GPS settings';
  END IF;
  IF p_id IS NULL THEN RAISE EXCEPTION 'Branch ID is required'; END IF;
  IF (p_latitude IS NULL) <> (p_longitude IS NULL) THEN
    RAISE EXCEPTION 'Latitude and longitude must both be configured';
  END IF;
  IF p_latitude IS NOT NULL AND
     (p_latitude NOT BETWEEN -90 AND 90 OR p_longitude NOT BETWEEN -180 AND 180) THEN
    RAISE EXCEPTION 'Latitude or longitude is outside the valid range';
  END IF;
  IF p_latitude IS NOT NULL AND (p_radius_m IS NULL OR p_radius_m <= 0) THEN
    RAISE EXCEPTION 'Geofence radius must be greater than zero';
  END IF;
  IF p_latitude IS NULL AND p_radius_m IS NOT NULL AND p_radius_m <= 0 THEN
    RAISE EXCEPTION 'Geofence radius must be greater than zero when supplied';
  END IF;
  UPDATE public.branches
     SET latitude = p_latitude,
         longitude = p_longitude,
         geofence_radius_m = CASE WHEN p_latitude IS NULL THEN NULL ELSE p_radius_m END
   WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Branch not found'; END IF;
END;
$function$;

-- Comp Off RPCs -> 'Comp Off' (balance read also allowed for self & 'Leave')
CREATE OR REPLACE FUNCTION public.smarthr_comp_off_balance(p_employee_id uuid)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_credits numeric;
  v_used numeric;
  v_adjustments numeric;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF auth.uid() <> p_employee_id
     AND NOT public.has_any_module_access(ARRAY['Comp Off', 'Leave']) THEN
    RAISE EXCEPTION 'Access denied';
  END IF;

  SELECT COALESCE(SUM(c.credit_days), 0) INTO v_credits
  FROM public.comp_off_credits c
  JOIN public.overtime_requests o ON o.id = c.overtime_request_id
  WHERE c.employee_id = p_employee_id
    AND o.status = 'approved'
    AND o.settlement_type = 'comp_off';

  SELECT COALESCE(SUM(l.end_date - l.start_date + 1), 0) INTO v_used
  FROM public.leave_requests l
  WHERE l.employee_id = p_employee_id
    AND l.leave_type = 'comp_off'
    AND l.status = 'approved';

  SELECT COALESCE(SUM(a.adjustment_days), 0) INTO v_adjustments
  FROM public.comp_off_balance_adjustments a
  WHERE a.employee_id = p_employee_id;

  RETURN GREATEST(0, v_credits + v_adjustments - v_used);
END;
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_adjust_comp_off_balance(
  p_employee_id uuid,
  p_adjustment_days numeric,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_current numeric;
  v_new numeric;
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.has_module_access('Comp Off') THEN RAISE EXCEPTION 'HR access required'; END IF;
  IF p_employee_id IS NULL OR p_adjustment_days IS NULL OR p_adjustment_days = 0 THEN
    RAISE EXCEPTION 'Employee and non-zero adjustment are required';
  END IF;
  IF p_adjustment_days * 2 <> trunc(p_adjustment_days * 2) THEN
    RAISE EXCEPTION 'Adjustment must be in 0.5-day increments';
  END IF;
  IF length(trim(COALESCE(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Please provide an adjustment reason (3+ characters)';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_employee_id::text, 0));
  v_current := public.smarthr_comp_off_balance(p_employee_id);
  v_new := v_current + p_adjustment_days;
  IF v_new < 0 THEN
    RAISE EXCEPTION 'Adjustment would make Comp Off balance negative. Current balance: %', v_current;
  END IF;

  INSERT INTO public.comp_off_balance_adjustments
    (employee_id, adjustment_days, reason, adjusted_by)
  VALUES (p_employee_id, p_adjustment_days, trim(p_reason), auth.uid())
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_comp_off_adjustment_history(p_employee_id uuid)
RETURNS TABLE (
  id uuid,
  employee_id uuid,
  adjustment_days numeric,
  reason text,
  adjusted_by uuid,
  adjusted_by_name text,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF auth.uid() <> p_employee_id AND NOT public.has_module_access('Comp Off') THEN
    RAISE EXCEPTION 'Access denied';
  END IF;
  RETURN QUERY
  SELECT a.id, a.employee_id, a.adjustment_days, a.reason,
         a.adjusted_by, COALESCE(p.full_name, 'HR user'), a.created_at
  FROM public.comp_off_balance_adjustments a
  LEFT JOIN public.profiles p ON p.id = a.adjusted_by
  WHERE a.employee_id = p_employee_id
  ORDER BY a.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_comp_off_ledger(
  p_start_date date DEFAULT NULL,
  p_end_date date DEFAULT NULL,
  p_employee_id uuid DEFAULT NULL
)
RETURNS TABLE (
  event_id text,
  employee_id uuid,
  employee_name text,
  event_type text,
  days numeric,
  event_date date,
  reason text,
  actor_name text,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.has_module_access('Comp Off') THEN RAISE EXCEPTION 'HR access required'; END IF;
  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'End date cannot be before start date';
  END IF;

  RETURN QUERY
  SELECT q.event_id, q.employee_id, q.employee_name, q.event_type,
         q.days, q.event_date, q.reason, q.actor_name, q.created_at
  FROM (
    SELECT ('OT-' || c.id::text) AS event_id,
           c.employee_id,
           COALESCE(ep.full_name, 'Employee') AS employee_name,
           'Credit'::text AS event_type,
           c.credit_days AS days,
           o.work_date AS event_date,
           COALESCE(o.reason, 'Approved OT settled as Comp Off') AS reason,
           COALESCE(ap.full_name, 'System') AS actor_name,
           c.created_at
    FROM public.comp_off_credits c
    JOIN public.overtime_requests o ON o.id = c.overtime_request_id
    LEFT JOIN public.profiles ep ON ep.id = c.employee_id
    LEFT JOIN public.profiles ap ON ap.id = o.reviewer_id
    WHERE o.status = 'approved' AND o.settlement_type = 'comp_off'

    UNION ALL

    SELECT ('ADJ-' || a.id::text),
           a.employee_id,
           COALESCE(ep.full_name, 'Employee'),
           CASE WHEN a.adjustment_days > 0 THEN 'Manual credit' ELSE 'Manual deduction' END,
           a.adjustment_days,
           a.created_at::date,
           a.reason,
           COALESCE(ap.full_name, 'HR user'),
           a.created_at
    FROM public.comp_off_balance_adjustments a
    LEFT JOIN public.profiles ep ON ep.id = a.employee_id
    LEFT JOIN public.profiles ap ON ap.id = a.adjusted_by

    UNION ALL

    SELECT ('LEAVE-' || l.id::text),
           l.employee_id,
           COALESCE(ep.full_name, 'Employee'),
           'Used'::text,
           -((l.end_date - l.start_date + 1)::numeric),
           l.start_date,
           COALESCE(l.reason, 'Approved Comp Off leave'),
           COALESCE(ap.full_name, 'HR user'),
           COALESCE(l.reviewed_at, l.created_at)
    FROM public.leave_requests l
    LEFT JOIN public.profiles ep ON ep.id = l.employee_id
    LEFT JOIN public.profiles ap ON ap.id = l.reviewed_by
    WHERE l.leave_type = 'comp_off' AND l.status = 'approved'
  ) q
  WHERE (p_employee_id IS NULL OR q.employee_id = p_employee_id)
    AND (p_start_date IS NULL OR q.event_date >= p_start_date)
    AND (p_end_date IS NULL OR q.event_date <= p_end_date)
  ORDER BY q.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_comp_off_balance_overview()
RETURNS TABLE (
  employee_id uuid,
  employee_name text,
  total_credits numeric,
  total_used numeric,
  manual_adjustments numeric,
  available_balance numeric
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.has_module_access('Comp Off') THEN RAISE EXCEPTION 'HR access required'; END IF;

  RETURN QUERY
  WITH credit_totals AS (
    SELECT c.employee_id, COALESCE(SUM(c.credit_days), 0)::numeric AS total_credits
    FROM public.comp_off_credits c
    JOIN public.overtime_requests o ON o.id = c.overtime_request_id
    WHERE o.status = 'approved' AND o.settlement_type = 'comp_off'
    GROUP BY c.employee_id
  ), leave_totals AS (
    SELECT l.employee_id,
           COALESCE(SUM(l.end_date - l.start_date + 1), 0)::numeric AS total_used
    FROM public.leave_requests l
    WHERE l.leave_type = 'comp_off' AND l.status = 'approved'
    GROUP BY l.employee_id
  ), adjustment_totals AS (
    SELECT a.employee_id, COALESCE(SUM(a.adjustment_days), 0)::numeric AS manual_adjustments
    FROM public.comp_off_balance_adjustments a
    GROUP BY a.employee_id
  )
  SELECT p.id,
         COALESCE(p.full_name, 'Unnamed employee'),
         COALESCE(c.total_credits, 0),
         COALESCE(l.total_used, 0),
         COALESCE(a.manual_adjustments, 0),
         GREATEST(0, COALESCE(c.total_credits, 0) + COALESCE(a.manual_adjustments, 0) - COALESCE(l.total_used, 0))
  FROM public.profiles p
  LEFT JOIN credit_totals c ON c.employee_id = p.id
  LEFT JOIN leave_totals l ON l.employee_id = p.id
  LEFT JOIN adjustment_totals a ON a.employee_id = p.id
  ORDER BY p.full_name NULLS LAST;
END;
$function$;

-- Helpdesk -> 'Helpdesk', Extra Payments -> 'Payroll'
CREATE OR REPLACE FUNCTION public.helpdesk_access(p_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT public.hr_letters_active()
     AND EXISTS (
       SELECT 1 FROM public.helpdesk_tickets
       WHERE id = p_id
         AND (employee_id = auth.uid() OR public.has_module_access('Helpdesk'))
     );
$function$;

CREATE OR REPLACE FUNCTION public.helpdesk_status(p_id uuid, p_status text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.has_module_access('Helpdesk') THEN
    RAISE EXCEPTION 'Not allowed';
  END IF;
  UPDATE public.helpdesk_tickets SET status = p_status WHERE id = p_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.helpdesk_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE e uuid;
BEGIN
  SELECT employee_id INTO e FROM public.helpdesk_tickets WHERE id = new.ticket_id;
  IF new.sender_id = e THEN
    INSERT INTO public.smarthr_notifications(recipient_id, title, body, event_type)
    SELECT p.id, 'Helpdesk message', 'A new employee support message is available.', 'helpdesk'
    FROM public.profiles p
    LEFT JOIN public.user_module_permissions ump ON ump.user_id = p.id
    WHERE p.status = 'active'
      AND p.id <> new.sender_id
      AND (
        p.role = 'super_admin'
        OR (p.role = 'hr' AND (ump.user_id IS NULL OR 'Helpdesk' = ANY(ump.modules)))
        OR (p.role = 'manager' AND ump.user_id IS NOT NULL AND 'Helpdesk' = ANY(ump.modules))
      );
  ELSE
    INSERT INTO public.smarthr_notifications(recipient_id, title, body, event_type)
    VALUES(e, 'Helpdesk reply', 'You have a new HR support message.', 'helpdesk');
  END IF;
  RETURN new;
END;
$function$;

CREATE OR REPLACE FUNCTION public.smarthr_request_notification_trigger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_title text;
  v_body text;
  v_recipient record;
  v_kind text := TG_ARGV[0];
  v_module text := CASE TG_ARGV[0]
    WHEN 'leave' THEN 'Leave'
    WHEN 'overtime' THEN 'OT'
    ELSE 'Attendance Management'
  END;
BEGIN
  IF TG_OP = 'INSERT' AND new.status = 'pending' THEN
    IF v_kind = 'leave' THEN
      v_title := 'New leave request'; v_body := 'An employee submitted a leave request.';
    ELSIF v_kind = 'overtime' THEN
      v_title := 'New overtime request'; v_body := 'An employee submitted an overtime request.';
    ELSE
      v_title := 'New attendance correction'; v_body := 'An employee requested an attendance correction.';
    END IF;
    FOR v_recipient IN
      SELECT p.id FROM public.profiles p
      LEFT JOIN public.user_module_permissions ump ON ump.user_id = p.id
      WHERE p.status = 'active'
        AND p.id <> new.employee_id
        AND (
          p.role = 'super_admin'
          OR (p.role = 'hr' AND (ump.user_id IS NULL OR v_module = ANY(ump.modules)))
          OR (p.role = 'manager' AND ump.user_id IS NOT NULL AND v_module = ANY(ump.modules))
        )
    LOOP
      PERFORM public.smarthr_emit_notification(v_recipient.id,
        v_kind || '_submitted', v_title, v_body, new.id);
    END LOOP;
  ELSIF TG_OP = 'UPDATE' AND old.status IS DISTINCT FROM new.status
    AND new.status IN ('approved','rejected') THEN
    v_title := CASE WHEN v_kind = 'leave' THEN 'Leave' WHEN v_kind = 'overtime' THEN 'Overtime' ELSE 'Attendance correction' END;
    PERFORM public.smarthr_emit_notification(new.employee_id,
      v_kind || '_' || new.status, v_title || ' ' || new.status,
      'Your ' || lower(v_title) || ' request has been ' || new.status || '.', new.id);
  END IF;
  RETURN new;
END;
$function$;

CREATE OR REPLACE FUNCTION public.extra_create(
  p_employee uuid,
  p_kind text,
  p_amount numeric,
  p_period date,
  p_reason text,
  p_mode text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v uuid;
BEGIN
  IF NOT public.has_module_access('Payroll') THEN RAISE EXCEPTION 'Not authorized'; END IF;
  IF NOT EXISTS(SELECT 1 FROM profiles WHERE id = p_employee AND status = 'active') THEN
    RAISE EXCEPTION 'Employee unavailable';
  END IF;
  INSERT INTO payroll_extra_payments(employee_id, kind, amount, period, reason, mode)
  VALUES(p_employee, p_kind, p_amount, date_trunc('month', p_period)::date, p_reason, p_mode)
  RETURNING id INTO v;
  RETURN v;
END;
$function$;

CREATE OR REPLACE FUNCTION public.extra_action(
  p_id uuid,
  p_action text,
  p_reference text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE e payroll_extra_payments%rowtype; i payroll_items%rowtype;
BEGIN
  IF NOT public.has_module_access('Payroll') THEN RAISE EXCEPTION 'Not authorized'; END IF;
  SELECT * INTO STRICT e FROM payroll_extra_payments WHERE id = p_id FOR UPDATE;
  IF p_action = 'approve' AND e.status = 'Pending' THEN
    UPDATE payroll_extra_payments SET status = 'Approved' WHERE id = p_id;
  ELSIF p_action = 'link' AND e.status = 'Approved' AND e.mode = 'With salary' AND e.item_id IS NULL THEN
    SELECT pi.* INTO STRICT i FROM payroll_items pi JOIN payroll_runs r ON r.id = pi.run_id
    WHERE pi.employee_id = e.employee_id AND r.pay_month = e.period AND r.status = 'draft' FOR UPDATE OF pi;
    PERFORM public.payroll_adjust(i.id, coalesce(i.bonus,0) + e.amount, coalesce(i.overtime_pay,0), coalesce(i.deductions,0));
    UPDATE payroll_extra_payments SET item_id = i.id WHERE id = p_id;
  ELSIF p_action = 'pay' AND e.status = 'Approved' AND e.mode = 'Separate' AND length(trim(coalesce(p_reference,''))) > 0 THEN
    UPDATE payroll_extra_payments SET status = 'Paid', paid_at = now(), payment_reference = p_reference WHERE id = p_id;
    INSERT INTO smarthr_notifications(recipient_id, title, body, event_type)
    VALUES(e.employee_id, e.kind || ' payment', 'Your payment has been confirmed. Open My Payslips.', 'payroll_extra');
  ELSE
    RAISE EXCEPTION 'Action not available';
  END IF;
END;
$function$;

-- Table RLS Policies updated to honor module-scoped permissions cleanly.
DO $$
BEGIN
  IF to_regclass('public.leave_requests') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS leave_read ON public.leave_requests';
    EXECUTE $pol$
      CREATE POLICY leave_read ON public.leave_requests FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['Leave','Reports','Payroll']))
    $pol$;
  END IF;

  IF to_regclass('public.overtime_requests') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS overtime_read ON public.overtime_requests';
    EXECUTE $pol$
      CREATE POLICY overtime_read ON public.overtime_requests FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['OT','Reports','Payroll']))
    $pol$;
  END IF;

  IF to_regclass('public.attendance_corrections') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS correction_read ON public.attendance_corrections';
    EXECUTE $pol$
      CREATE POLICY correction_read ON public.attendance_corrections FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_module_access('Attendance Management'))
    $pol$;
  END IF;

  IF to_regclass('public.attendance_exception_reviews') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS attendance_exception_review_read ON public.attendance_exception_reviews';
    EXECUTE $pol$
      CREATE POLICY attendance_exception_review_read ON public.attendance_exception_reviews FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['Attendance Management','Reports']))
    $pol$;
  END IF;

  IF to_regclass('public.attendance_exception_review_audit') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS exception_review_audit_read ON public.attendance_exception_review_audit';
    EXECUTE $pol$
      CREATE POLICY exception_review_audit_read ON public.attendance_exception_review_audit FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['Attendance Management','Reports']))
    $pol$;
  END IF;

  IF to_regclass('public.shift_assignments') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS shifts_read ON public.shift_assignments';
    EXECUTE $pol$
      CREATE POLICY shifts_read ON public.shift_assignments FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['Shifts','Attendance Management','Reports','Payroll']))
    $pol$;
  END IF;

  IF to_regclass('public.employee_default_shifts') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS employee_default_shifts_read ON public.employee_default_shifts';
    EXECUTE $pol$
      CREATE POLICY employee_default_shifts_read ON public.employee_default_shifts FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['Shifts','Attendance Management','Reports','Payroll']))
    $pol$;
  END IF;

  IF to_regclass('public.employee_default_shift_history') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS employee_default_shift_history_read ON public.employee_default_shift_history';
    EXECUTE $pol$
      CREATE POLICY employee_default_shift_history_read ON public.employee_default_shift_history FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['Shifts','Attendance Management','Reports','Payroll']))
    $pol$;
  END IF;

  IF to_regclass('public.employee_records') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS employee_record_read ON public.employee_records';
    EXECUTE $pol$
      CREATE POLICY employee_record_read ON public.employee_records FOR SELECT TO authenticated
      USING (
        user_id = (SELECT auth.uid())
        OR public.has_any_module_access(ARRAY[
          'Employees','Organization','Attendance Management','Leave',
          'Comp Off','OT','Shifts','Reports','Payroll','HR Letters','Helpdesk'
        ])
      )
    $pol$;
  END IF;

  IF to_regclass('public.employee_weekly_off') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS employee_weekly_off_read ON public.employee_weekly_off';
    EXECUTE $pol$
      CREATE POLICY employee_weekly_off_read ON public.employee_weekly_off FOR SELECT TO authenticated
      USING (employee_id = (SELECT auth.uid()) OR public.has_any_module_access(ARRAY['Employees','Reports','Payroll']))
    $pol$;
  END IF;

  IF to_regclass('public.profiles') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS staff_directory_read ON public.profiles';
    EXECUTE $pol$
      CREATE POLICY staff_directory_read ON public.profiles FOR SELECT TO authenticated
      USING (
        public.has_any_module_access(ARRAY[
          'Employees','Attendance Management','Leave','Comp Off','OT',
          'Shifts','Reports','Payroll','HR Letters','Helpdesk'
        ])
        OR (status = 'active' AND public.is_active_member())
      )
    $pol$;
  END IF;

  IF to_regclass('public.company_announcements') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS company_announcements_read_target ON public.company_announcements';
    EXECUTE $pol$
      CREATE POLICY company_announcements_read_target ON public.company_announcements FOR SELECT TO authenticated
      USING (public.has_module_access('Announcements & Events') OR public.smarthr_can_view_announcement(id))
    $pol$;
    EXECUTE 'DROP POLICY IF EXISTS company_announcements_insert_hr ON public.company_announcements';
    EXECUTE $pol$
      CREATE POLICY company_announcements_insert_hr ON public.company_announcements FOR INSERT TO authenticated
      WITH CHECK (public.has_module_access('Announcements & Events') AND created_by = (SELECT auth.uid()))
    $pol$;
    EXECUTE 'DROP POLICY IF EXISTS company_announcements_update_hr ON public.company_announcements';
    EXECUTE $pol$
      CREATE POLICY company_announcements_update_hr ON public.company_announcements FOR UPDATE TO authenticated
      USING (public.has_module_access('Announcements & Events')) WITH CHECK (public.has_module_access('Announcements & Events'))
    $pol$;
    EXECUTE 'DROP POLICY IF EXISTS company_announcements_delete_hr ON public.company_announcements';
    EXECUTE $pol$
      CREATE POLICY company_announcements_delete_hr ON public.company_announcements FOR DELETE TO authenticated
      USING (public.has_module_access('Announcements & Events'))
    $pol$;
  END IF;

  IF to_regclass('public.helpdesk_tickets') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS hd_ticket_read ON public.helpdesk_tickets';
    EXECUTE $pol$
      CREATE POLICY hd_ticket_read ON public.helpdesk_tickets FOR SELECT TO authenticated
      USING (public.hr_letters_active() AND (employee_id = auth.uid() OR public.has_module_access('Helpdesk')))
    $pol$;
    EXECUTE 'DROP POLICY IF EXISTS hd_ticket_create ON public.helpdesk_tickets';
    EXECUTE $pol$
      CREATE POLICY hd_ticket_create ON public.helpdesk_tickets FOR INSERT TO authenticated
      WITH CHECK (public.hr_letters_active() AND created_by = auth.uid() AND status = 'Open' AND (employee_id = auth.uid() OR public.has_module_access('Helpdesk')))
    $pol$;
  END IF;

  IF to_regclass('public.payroll_extra_payments') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS extra_read ON public.payroll_extra_payments';
    EXECUTE $pol$
      CREATE POLICY extra_read ON public.payroll_extra_payments FOR SELECT TO authenticated
      USING (public.has_module_access('Payroll') OR (public.hr_letters_active() AND employee_id = auth.uid() AND status = 'Paid'))
    $pol$;
  END IF;

  IF to_regclass('public.payroll_runs') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS payroll_runs_read ON public.payroll_runs';
    EXECUTE $pol$
      CREATE POLICY payroll_runs_read ON public.payroll_runs FOR SELECT TO authenticated
      USING (public.has_any_module_access(ARRAY['Payroll','Reports']) OR public.payroll_can_read_run(id))
    $pol$;
  END IF;

  IF to_regclass('public.payroll_items') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS payroll_items_read ON public.payroll_items';
    EXECUTE $pol$
      CREATE POLICY payroll_items_read ON public.payroll_items FOR SELECT TO authenticated
      USING (public.has_any_module_access(ARRAY['Payroll','Reports']) OR public.payroll_can_read_item(run_id, employee_id))
    $pol$;
  END IF;

  IF to_regclass('public.salary_structures') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS salary_read ON public.salary_structures';
    EXECUTE $pol$
      CREATE POLICY salary_read ON public.salary_structures FOR SELECT TO authenticated
      USING (public.has_any_module_access(ARRAY['Payroll','Reports']) OR employee_id = (SELECT auth.uid()))
    $pol$;
  END IF;

  IF to_regclass('public.payroll_audit_logs') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS payroll_audit_hr_read ON public.payroll_audit_logs';
    EXECUTE $pol$
      CREATE POLICY payroll_audit_hr_read ON public.payroll_audit_logs FOR SELECT TO authenticated
      USING (public.has_any_module_access(ARRAY['Payroll','Reports']))
    $pol$;
  END IF;
END $$;

COMMIT;
