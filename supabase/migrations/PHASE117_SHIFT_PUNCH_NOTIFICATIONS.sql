-- SmartHr v0.8 - Phase 117: Daily shift-based punch in/out alerts,
-- missed punch reminders, and late-in / early-out correction alerts.
-- Run in Supabase SQL Editor AFTER PHASE116_PUSH_NOTIFICATIONS.sql.
--
-- Features:
--   1. Daily Punch-In notification at each employee's assigned shift start
--      (skips weekly off, mandatory holidays, and approved leave).
--   2. Missed Punch-In reminder if no punch-in after shift start + grace.
--   3. Daily Punch-Out notification at shift end (when still clocked in).
--   4. Missed Punch-Out reminder if still clocked in after shift end + 20 min.
--   5. Instant Late-In and Early-Out alerts on punch in/out, prompting the
--      employee to submit an Attendance Correction or contact HR.
--   6. pg_cron schedule every 5 minutes in Asia/Kolkata time (supports overnight shifts).

BEGIN;

CREATE TABLE IF NOT EXISTS public.shift_notification_log (
  employee_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  work_date date NOT NULL,
  kind text NOT NULL,
  sent_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (employee_id, work_date, kind)
);

ALTER TABLE public.shift_notification_log ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.smarthr_send_shift_notification(
  p_employee_id uuid,
  p_work_date date,
  p_kind text,
  p_event_type text,
  p_title text,
  p_body text
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  INSERT INTO public.shift_notification_log(employee_id, work_date, kind)
  VALUES (p_employee_id, p_work_date, p_kind)
  ON CONFLICT (employee_id, work_date, kind) DO NOTHING;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  INSERT INTO public.smarthr_notifications(recipient_id, title, body, event_type)
  VALUES (p_employee_id, p_title, p_body, p_event_type);

  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION public.smarthr_resolve_employee_shift(
  p_employee_id uuid,
  p_work_date date
) RETURNS TABLE (
  shift_name text,
  start_ts timestamptz,
  end_ts timestamptz,
  grace_minutes integer,
  start_label text,
  end_label text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_branch_id uuid;
  v_shift_id uuid;
  v_name text;
  v_start_time time;
  v_end_time time;
  v_grace integer;
  v_has_history boolean;
BEGIN
  IF p_employee_id IS NULL OR p_work_date IS NULL THEN
    RETURN;
  END IF;

  -- Active accounts only.
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles p
     WHERE p.id = p_employee_id AND p.status = 'active'
  ) THEN
    RETURN;
  END IF;

  -- Skip weekly off (Monday=1 ... Sunday=7).
  IF EXISTS (
    SELECT 1 FROM public.employee_weekly_off w
     WHERE w.employee_id = p_employee_id
       AND extract(isodow FROM p_work_date)::int = ANY(w.weekdays)
  ) THEN
    RETURN;
  END IF;

  SELECT er.branch_id
    INTO v_branch_id
    FROM public.employee_records er
   WHERE er.user_id = p_employee_id;

  -- Skip mandatory (non-optional) holidays for all branches or the employee's branch.
  IF EXISTS (
    SELECT 1 FROM public.holidays h
     WHERE h.holiday_date = p_work_date
       AND coalesce(h.is_optional, false) = false
       AND (h.branch_id IS NULL OR h.branch_id = v_branch_id)
  ) THEN
    RETURN;
  END IF;

  -- Skip days with approved leave.
  IF EXISTS (
    SELECT 1 FROM public.leave_requests lr
     WHERE lr.employee_id = p_employee_id
       AND lr.status = 'approved'
       AND p_work_date BETWEEN lr.start_date AND lr.end_date
  ) THEN
    RETURN;
  END IF;

  -- 1. Date-specific shift assignment wins.
  SELECT sa.shift_id
    INTO v_shift_id
    FROM public.shift_assignments sa
   WHERE sa.employee_id = p_employee_id
     AND sa.work_date = p_work_date
   LIMIT 1;

  -- 2. Otherwise latest recurring shift (including history when PHASE110 is installed).
  IF v_shift_id IS NULL THEN
    v_has_history := to_regclass('public.employee_default_shift_history') IS NOT NULL;
    IF v_has_history THEN
      EXECUTE $q$
        SELECT s.shift_id
        FROM (
          SELECT eds.shift_id, eds.effective_from, 1 AS rnk
            FROM public.employee_default_shifts eds
           WHERE eds.employee_id = $1 AND eds.effective_from <= $2
          UNION ALL
          SELECT h.shift_id, h.effective_from, 0 AS rnk
            FROM public.employee_default_shift_history h
           WHERE h.employee_id = $1 AND h.effective_from <= $2
        ) s
        ORDER BY s.effective_from DESC, s.rnk DESC
        LIMIT 1
      $q$ INTO v_shift_id USING p_employee_id, p_work_date;
    ELSE
      SELECT eds.shift_id
        INTO v_shift_id
        FROM public.employee_default_shifts eds
       WHERE eds.employee_id = p_employee_id
         AND eds.effective_from <= p_work_date
       ORDER BY eds.effective_from DESC
       LIMIT 1;
    END IF;
  END IF;

  IF v_shift_id IS NULL THEN
    RETURN;
  END IF;

  SELECT st.name, st.start_time::time, st.end_time::time, coalesce(st.grace_minutes::integer, 15)
    INTO v_name, v_start_time, v_end_time, v_grace
    FROM public.shift_templates st
   WHERE st.id = v_shift_id;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  shift_name := coalesce(nullif(trim(v_name), ''), 'Assigned');
  start_ts := (p_work_date::timestamp + v_start_time) AT TIME ZONE 'Asia/Kolkata';
  end_ts := CASE
    WHEN v_end_time <= v_start_time
      THEN ((p_work_date + 1)::timestamp + v_end_time) AT TIME ZONE 'Asia/Kolkata'
    ELSE (p_work_date::timestamp + v_end_time) AT TIME ZONE 'Asia/Kolkata'
  END;
  grace_minutes := v_grace;
  start_label := to_char(v_start_time, 'FMHH12:MI AM');
  end_label := to_char(v_end_time, 'FMHH12:MI AM');
  RETURN NEXT;
END $$;

CREATE OR REPLACE FUNCTION public.smarthr_process_shift_notifications()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_now timestamptz := now();
  v_today date := (v_now AT TIME ZONE 'Asia/Kolkata')::date;
  v_date date;
  v_emp record;
  v_shift record;
  v_has_punch boolean;
  v_has_open boolean;
  v_count integer := 0;
BEGIN
  -- Evaluate yesterday (for overnight shifts finishing today) and today.
  FOR v_date IN SELECT d FROM unnest(ARRAY[v_today - 1, v_today]) AS d LOOP
    FOR v_emp IN
      SELECT p.id FROM public.profiles p WHERE p.status = 'active'
    LOOP
      SELECT * INTO v_shift
        FROM public.smarthr_resolve_employee_shift(v_emp.id, v_date)
       LIMIT 1;
      IF NOT FOUND THEN
        CONTINUE;
      END IF;

      SELECT
        EXISTS (
          SELECT 1 FROM public.attendance_sessions s
           WHERE s.user_id = v_emp.id
             AND s.clock_in >= v_shift.start_ts - interval '4 hours'
             AND s.clock_in <= v_shift.end_ts
        ),
        EXISTS (
          SELECT 1 FROM public.attendance_sessions s
           WHERE s.user_id = v_emp.id
             AND s.clock_in >= v_shift.start_ts - interval '4 hours'
             AND s.clock_in <= v_shift.end_ts
             AND s.clock_out IS NULL
        )
      INTO v_has_punch, v_has_open;

      -- 1. Daily Punch-In notification (5 min before to 20 min after shift start)
      IF NOT v_has_punch
         AND v_now >= v_shift.start_ts - interval '5 minutes'
         AND v_now <= v_shift.start_ts + interval '20 minutes' THEN
        IF public.smarthr_send_shift_notification(
          v_emp.id, v_date, 'punch_in', 'attendance_punch_in',
          'Time to Punch In',
          'Your ' || v_shift.shift_name || ' shift (' || v_shift.start_label || ' – ' || v_shift.end_label || ') is starting. Please punch in on SmartHr.'
        ) THEN
          v_count := v_count + 1;
        END IF;
      END IF;

      -- 2. Missed Punch-In reminder (after grace period, up to 2 hours past shift start)
      IF NOT v_has_punch
         AND v_now >= v_shift.start_ts + make_interval(mins => greatest(v_shift.grace_minutes, 15))
         AND v_now <= least(v_shift.end_ts, v_shift.start_ts + interval '2 hours') THEN
        IF public.smarthr_send_shift_notification(
          v_emp.id, v_date, 'punch_in_reminder', 'attendance_punch_in_reminder',
          'Missed Punch-In Reminder',
          'You have not punched in yet for your ' || v_shift.shift_name || ' shift (' || v_shift.start_label || '). Please punch in now or contact HR.'
        ) THEN
          v_count := v_count + 1;
        END IF;
      END IF;

      -- 3. Daily Punch-Out notification (at shift end, if still clocked in)
      IF v_has_open
         AND v_now >= v_shift.end_ts
         AND v_now <= v_shift.end_ts + interval '20 minutes' THEN
        IF public.smarthr_send_shift_notification(
          v_emp.id, v_date, 'punch_out', 'attendance_punch_out',
          'Time to Punch Out',
          'Your ' || v_shift.shift_name || ' shift ended at ' || v_shift.end_label || '. Please remember to punch out on SmartHr.'
        ) THEN
          v_count := v_count + 1;
        END IF;
      END IF;

      -- 4. Missed Punch-Out reminder (20 min to 4 hours after shift end if still clocked in)
      IF v_has_open
         AND v_now >= v_shift.end_ts + interval '20 minutes'
         AND v_now <= v_shift.end_ts + interval '4 hours' THEN
        IF public.smarthr_send_shift_notification(
          v_emp.id, v_date, 'punch_out_reminder', 'attendance_punch_out_reminder',
          'Missed Punch-Out Reminder',
          'You forgot to punch out for your ' || v_shift.shift_name || ' shift (' || v_shift.end_label || '). Please punch out, submit an Attendance Correction, or contact HR.'
        ) THEN
          v_count := v_count + 1;
        END IF;
      END IF;
    END LOOP;
  END LOOP;

  RETURN v_count;
END $$;

CREATE OR REPLACE FUNCTION public.smarthr_attendance_punch_notify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_today date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_in_date date := (NEW.clock_in AT TIME ZONE 'Asia/Kolkata')::date;
  v_date date;
  v_shift record;
  v_first_in timestamptz;
  v_late_mins integer;
  v_early_mins integer;
BEGIN
  -- Skip historical backfills/corrections older than yesterday.
  IF v_in_date < v_today - 1 THEN
    RETURN NEW;
  END IF;

  -- Match today's shift or yesterday's overnight shift covering NEW.clock_in.
  FOR v_date IN SELECT d FROM unnest(ARRAY[v_in_date, v_in_date - 1]) AS d LOOP
    SELECT * INTO v_shift
      FROM public.smarthr_resolve_employee_shift(NEW.user_id, v_date)
     LIMIT 1;
    IF FOUND
       AND NEW.clock_in >= v_shift.start_ts - interval '4 hours'
       AND NEW.clock_in <= v_shift.end_ts THEN

      -- Late In check on first clock-in of the shift.
      IF TG_OP = 'INSERT' THEN
        SELECT min(s.clock_in) INTO v_first_in
          FROM public.attendance_sessions s
         WHERE s.user_id = NEW.user_id
           AND s.clock_in >= v_shift.start_ts - interval '4 hours'
           AND s.clock_in <= v_shift.end_ts;

        IF v_first_in IS NOT NULL
           AND v_first_in > v_shift.start_ts + make_interval(mins => v_shift.grace_minutes) THEN
          v_late_mins := greatest(
            1,
            floor(extract(epoch FROM (v_first_in - (v_shift.start_ts + make_interval(mins => v_shift.grace_minutes)))) / 60)::int
          );
          PERFORM public.smarthr_send_shift_notification(
            NEW.user_id, v_date, 'late_in', 'attendance_late_in',
            'Late In Alert',
            'You punched in ' || v_late_mins || ' min late for your ' || v_shift.shift_name || ' shift (' || v_shift.start_label || '). Please submit an Attendance Correction or contact HR.'
          );
        END IF;
      END IF;

      -- Early Out check when clocking out before scheduled shift end.
      IF NEW.clock_out IS NOT NULL
         AND (TG_OP = 'INSERT' OR OLD.clock_out IS DISTINCT FROM NEW.clock_out)
         AND NEW.clock_out < v_shift.end_ts THEN
        v_early_mins := greatest(
          1,
          ceil(extract(epoch FROM (v_shift.end_ts - NEW.clock_out)) / 60)::int
        );
        PERFORM public.smarthr_send_shift_notification(
          NEW.user_id, v_date, 'early_out', 'attendance_early_out',
          'Early Out Alert',
          'You punched out ' || v_early_mins || ' min early before your ' || v_shift.shift_name || ' shift ends (' || v_shift.end_label || '). Please submit an Attendance Correction or contact HR.'
        );
      END IF;

      EXIT;
    END IF;
  END LOOP;

  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RETURN NEW; -- Never block attendance punches if notification logging fails.
END $$;

DROP TRIGGER IF EXISTS trg_smarthr_attendance_punch_notify ON public.attendance_sessions;
CREATE TRIGGER trg_smarthr_attendance_punch_notify
AFTER INSERT OR UPDATE OF clock_out ON public.attendance_sessions
FOR EACH ROW EXECUTE FUNCTION public.smarthr_attendance_punch_notify();

REVOKE ALL ON FUNCTION public.smarthr_send_shift_notification(uuid, date, text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.smarthr_resolve_employee_shift(uuid, date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.smarthr_process_shift_notifications() FROM PUBLIC;

-- Schedule every 5 minutes (requires pg_cron enabled on Supabase).
CREATE EXTENSION IF NOT EXISTS pg_cron;

DO $$
DECLARE v_job_id bigint;
BEGIN
  FOR v_job_id IN
    SELECT jobid FROM cron.job WHERE jobname = 'smarthr-shift-punch-notifications'
  LOOP
    PERFORM cron.unschedule(v_job_id);
  END LOOP;
END $$;

SELECT cron.schedule(
  'smarthr-shift-punch-notifications',
  '*/5 * * * *',
  $$SELECT public.smarthr_process_shift_notifications();$$
);

COMMIT;
