-- SmartHR v0.4 attendance correction support
-- Built against the supplied Supabase schema export.
-- Adds Missing Punch In / Missing Punch Out while preserving the existing
-- attendance_corrections table, existing request RPC, and notification trigger.
--
-- Apply in Supabase SQL Editor after reviewing/backing up production.
-- This migration is transactional and uses only the existing tables.

BEGIN;

-- The live schema currently requires a session, an OUT timestamp, and
-- requested_clock_out > requested_clock_in. Missing Punch In has no session
-- yet and no requested OUT time, so relax only those specific constraints.
ALTER TABLE public.attendance_corrections
  ALTER COLUMN session_id DROP NOT NULL,
  ALTER COLUMN requested_clock_out DROP NOT NULL;

ALTER TABLE public.attendance_corrections
  ADD COLUMN IF NOT EXISTS correction_type text NOT NULL DEFAULT 'edit_both',
  ADD COLUMN IF NOT EXISTS requested_attendance_date date,
  ADD COLUMN IF NOT EXISTS requested_punch_time timestamptz;

-- Keep the existing time-order rule for requests that contain both punches.
ALTER TABLE public.attendance_corrections
  DROP CONSTRAINT IF EXISTS correction_time_order;

ALTER TABLE public.attendance_corrections
  ADD CONSTRAINT correction_time_order
  CHECK (
    requested_clock_out IS NULL
    OR requested_clock_out > requested_clock_in
  );

ALTER TABLE public.attendance_corrections
  DROP CONSTRAINT IF EXISTS attendance_corrections_type_check;

ALTER TABLE public.attendance_corrections
  ADD CONSTRAINT attendance_corrections_type_check
  CHECK (correction_type IN ('missing_in', 'missing_out', 'edit_both'));

-- Admin is an existing application role, but the supplied schema's read
-- policy only includes HR and Super Admin. Add admin read access without
-- widening employee access or changing the existing policy.
DROP POLICY IF EXISTS correction_read_admin ON public.attendance_corrections;

CREATE POLICY correction_read_admin
ON public.attendance_corrections
FOR SELECT
TO authenticated
USING (
  EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.id = (SELECT auth.uid())
      AND p.status = 'active'
      AND p.role = 'admin'
  )
);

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

    SELECT *
      INTO v_session
      FROM public.attendance_sessions s
     WHERE s.id = p_session_id
       AND s.user_id = v_user
     FOR UPDATE;

    IF NOT FOUND OR v_session.clock_out IS NOT NULL THEN
      RAISE EXCEPTION 'Open attendance session not found';
    END IF;

    IF (v_session.clock_in AT TIME ZONE 'Asia/Kolkata')::date <> p_attendance_date
       OR (p_punch_time AT TIME ZONE 'Asia/Kolkata')::date <> p_attendance_date THEN
      RAISE EXCEPTION 'Session and punch time must match the selected date';
    END IF;

    IF p_punch_time <= v_session.clock_in
       OR p_punch_time - v_session.clock_in > interval '24 hours' THEN
      RAISE EXCEPTION 'Invalid Punch Out time';
    END IF;

    v_in := v_session.clock_in;
    v_out := p_punch_time;

  ELSE
    IF p_session_id IS NULL OR p_in IS NULL OR p_out IS NULL OR p_out <= p_in THEN
      RAISE EXCEPTION 'Select a completed session and valid corrected punch times';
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
  v_role text;
  v_request public.attendance_corrections%ROWTYPE;
  v_new_session uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT p.role
    INTO v_role
    FROM public.profiles p
   WHERE p.id = v_user
     AND p.status = 'active';

  IF v_role IS NULL OR v_role NOT IN ('super_admin', 'admin', 'hr') THEN
    RAISE EXCEPTION 'Only Super Admin, Admin, or HR can review attendance corrections';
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
      -- Prevent duplicate sessions for the same employee/date and preserve
      -- the existing one-open-session unique index.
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

REVOKE ALL ON FUNCTION public.request_attendance_correction_v04(
  uuid, text, date, timestamptz, timestamptz, timestamptz, text
) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.review_attendance_correction_v04(uuid, boolean) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.request_attendance_correction_v04(
  uuid, text, date, timestamptz, timestamptz, timestamptz, text
) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_attendance_correction_v04(uuid, boolean)
TO authenticated;

COMMIT;
