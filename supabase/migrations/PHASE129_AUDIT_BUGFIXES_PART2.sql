-- SmartHr Phase 129: Full-app audit bugfixes (Part 2)
-- Safe, idempotent migration to:
--   1. Align hr_review_attendance_exception, payroll_generate,
--      payroll_schedule_salary_change, smarthr_comp_off_ledger, and
--      smarthr_my_comp_off_ledger date checks to Asia/Kolkata instead of DB UTC.
--   2. Prevent future-dated initial salary structure schedules from leaking
--      future salary amounts into earlier payroll months.

BEGIN;

-- 1. hr_review_attendance_exception(): use Asia/Kolkata business date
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
DECLARE
  v_has_shift boolean := false;
  v_today_ist date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Attendance Management', 'Reports']) THEN
    RAISE EXCEPTION 'HR/Admin role required';
  END IF;
  IF p_employee_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.profiles WHERE id = p_employee_id
  ) THEN RAISE EXCEPTION 'Employee not found'; END IF;
  IF p_work_date IS NULL OR p_work_date > v_today_ist THEN
    RAISE EXCEPTION 'Invalid review date'; END IF;
  IF p_decision NOT IN ('approved','rejected') THEN
    RAISE EXCEPTION 'Invalid decision'; END IF;
  IF char_length(trim(coalesce(p_note,''))) NOT BETWEEN 5 AND 500 THEN
    RAISE EXCEPTION 'Review note must be 5-500 characters'; END IF;

  v_has_shift := EXISTS (
    SELECT 1 FROM public.shift_assignments
    WHERE employee_id = p_employee_id AND work_date = p_work_date
  ) OR EXISTS (
    SELECT 1 FROM public.employee_default_shifts
    WHERE employee_id = p_employee_id AND effective_from <= p_work_date
  );

  IF NOT v_has_shift AND to_regclass('public.employee_default_shift_history') IS NOT NULL THEN
    EXECUTE 'SELECT EXISTS (SELECT 1 FROM public.employee_default_shift_history WHERE employee_id = $1 AND effective_from <= $2)'
      INTO v_has_shift
      USING p_employee_id, p_work_date;
  END IF;

  IF NOT v_has_shift THEN
    RAISE EXCEPTION 'No assigned shift for review date';
  END IF;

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

-- 2. payroll_schedule_salary_change(): IST range check & zero baseline when initial salary starts in the future
CREATE OR REPLACE FUNCTION public.payroll_schedule_salary_change(
  p_employee uuid, p_effective_from date,
  p_basic numeric, p_hra numeric, p_allowances numeric, p_deductions numeric,
  p_note text DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_cur record;
  v_app record;
  v_has_cur boolean;
  v_has_app boolean;
  v_today_ist date := (now() AT TIME ZONE 'Asia/Kolkata')::date;
  v_has_versions boolean;
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  IF p_employee IS NULL OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_employee AND status = 'active') THEN
    RAISE EXCEPTION 'Active employee required';
  END IF;
  IF p_effective_from IS NULL THEN RAISE EXCEPTION 'Effective date is required'; END IF;
  IF p_effective_from < date '2000-01-02' OR p_effective_from > (v_today_ist + interval '5 years')::date THEN
    RAISE EXCEPTION 'Effective date is out of range';
  END IF;
  IF p_basic IS NULL OR p_hra IS NULL OR p_allowances IS NULL OR p_deductions IS NULL
     OR least(p_basic, p_hra, p_allowances, p_deductions) < 0
     OR greatest(p_basic, p_hra, p_allowances, p_deductions) > 100000000 THEN
    RAISE EXCEPTION 'Invalid salary amounts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.payroll_runs
              WHERE status = 'approved' AND pay_month >= date_trunc('month', p_effective_from)::date) THEN
    RAISE EXCEPTION 'Payroll from that month is already approved. Choose an effective date after the last approved payroll month.';
  END IF;

  SELECT * INTO v_cur FROM public.salary_structures WHERE employee_id = p_employee;
  v_has_cur := FOUND;
  v_has_versions := EXISTS (SELECT 1 FROM public.salary_structure_versions WHERE employee_id = p_employee);

  -- Keep today's salary as the opening version the first time history is created.
  IF v_has_cur AND NOT v_has_versions THEN
    INSERT INTO public.salary_structure_versions(employee_id, effective_from, basic, hra, allowances, standard_deductions, note)
    VALUES (p_employee, date '2000-01-01', v_cur.basic, v_cur.hra, v_cur.allowances, v_cur.standard_deductions,
            'Opening salary before version history')
    ON CONFLICT (employee_id, effective_from) DO NOTHING;
  ELSIF NOT v_has_cur AND NOT v_has_versions AND p_effective_from > v_today_ist THEN
    INSERT INTO public.salary_structure_versions(employee_id, effective_from, basic, hra, allowances, standard_deductions, note)
    VALUES (p_employee, date '2000-01-01', 0, 0, 0, 0,
            'Zero baseline before future salary start date')
    ON CONFLICT (employee_id, effective_from) DO NOTHING;
  END IF;

  -- Nothing to do when the values already apply on that date.
  SELECT * INTO v_app FROM public.salary_structure_versions
   WHERE employee_id = p_employee AND effective_from <= p_effective_from
   ORDER BY effective_from DESC LIMIT 1;
  v_has_app := FOUND;
  IF v_has_app THEN
    IF (v_app.basic, v_app.hra, v_app.allowances, v_app.standard_deductions)
       IS NOT DISTINCT FROM (p_basic, p_hra, p_allowances, p_deductions) THEN RETURN; END IF;
  ELSIF v_has_cur THEN
    IF (v_cur.basic, v_cur.hra, v_cur.allowances, v_cur.standard_deductions)
       IS NOT DISTINCT FROM (p_basic, p_hra, p_allowances, p_deductions) THEN RETURN; END IF;
  END IF;

  INSERT INTO public.salary_structure_versions(employee_id, effective_from, basic, hra, allowances, standard_deductions, note)
  VALUES (p_employee, p_effective_from, p_basic, p_hra, p_allowances, p_deductions, p_note)
  ON CONFLICT (employee_id, effective_from) DO UPDATE
    SET basic = excluded.basic, hra = excluded.hra, allowances = excluded.allowances,
        standard_deductions = excluded.standard_deductions, note = excluded.note,
        created_at = now(), created_by = auth.uid();

  -- Make sure a salary_structures row exists without prematurely exposing future amounts.
  IF NOT v_has_cur AND p_effective_from > v_today_ist THEN
    INSERT INTO public.salary_structures(employee_id, basic, hra, allowances, standard_deductions)
    VALUES (p_employee, 0, 0, 0, 0)
    ON CONFLICT (employee_id) DO NOTHING;
  ELSE
    INSERT INTO public.salary_structures(employee_id, basic, hra, allowances, standard_deductions)
    VALUES (p_employee, p_basic, p_hra, p_allowances, p_deductions)
    ON CONFLICT (employee_id) DO NOTHING;
  END IF;

  PERFORM public.payroll_apply_due_salary_versions();
END $$;

REVOKE ALL ON FUNCTION public.payroll_schedule_salary_change(uuid,date,numeric,numeric,numeric,numeric,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_schedule_salary_change(uuid,date,numeric,numeric,numeric,numeric,text) TO authenticated;

-- 3. payroll_generate(): IST future-month check + avoid leaking future version salaries into earlier months
CREATE OR REPLACE FUNCTION public.payroll_generate(p_month date)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF NOT public.has_module_access('Payroll') THEN
    RAISE EXCEPTION 'HR access required';
  END IF;

  IF p_month IS NULL
     OR p_month <> date_trunc('month', p_month)::date THEN
    RAISE EXCEPTION 'Use first day of month';
  END IF;

  IF p_month > date_trunc('month', (now() AT TIME ZONE 'Asia/Kolkata'))::date THEN
    RAISE EXCEPTION 'Future payroll not allowed';
  END IF;

  PERFORM public.payroll_apply_due_salary_versions();
  INSERT INTO public.payroll_runs(pay_month, created_by)
  VALUES (p_month, auth.uid())
  ON CONFLICT (pay_month) DO NOTHING;

  SELECT id INTO v_id
  FROM public.payroll_runs
  WHERE pay_month = p_month
  FOR UPDATE;

  IF (
    SELECT status
    FROM public.payroll_runs
    WHERE id = v_id
  ) = 'approved' THEN
    RAISE EXCEPTION 'Approved payroll is locked';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.payroll_items
    WHERE run_id = v_id
  ) THEN
    RAISE EXCEPTION
      'Draft already contains salary records. Regeneration blocked.';
  END IF;

  INSERT INTO public.payroll_items (
    run_id, employee_id, basic, hra, allowances,
    deductions, overtime_pay, approved_overtime_minutes,
    attended_days, expected_work_days, attendance_prorated,
    advance_deduction, other_deduction, loan_deduction
  )
  SELECT
    v_id,
    s.employee_id,

    CASE WHEN dw.employee_id IS NOT NULL AND coalesce(dw.daily_rate, 0) > 0
      THEN round(
        dw.daily_rate * least(
          coalesce(pd.payable_days, 0::numeric),
          extract(day FROM
            (p_month + interval '1 month - 1 day')
          )::numeric
        ), 2)
      ELSE round(
        (CASE WHEN hsv.has_versions THEN coalesce(sv.basic, 0) ELSE s.basic END) * factor.ratio, 2)
    END,

    CASE WHEN dw.employee_id IS NOT NULL AND coalesce(dw.daily_rate, 0) > 0
      THEN 0 ELSE round(
        (CASE WHEN hsv.has_versions THEN coalesce(sv.hra, 0) ELSE s.hra END) * factor.ratio, 2)
    END,

    CASE WHEN dw.employee_id IS NOT NULL AND coalesce(dw.daily_rate, 0) > 0
      THEN 0 ELSE round(
        (CASE WHEN hsv.has_versions THEN coalesce(sv.allowances, 0) ELSE s.allowances END) * factor.ratio, 2)
    END,

    (CASE WHEN hsv.has_versions THEN coalesce(sv.standard_deductions, 0) ELSE s.standard_deductions END)
      + coalesce(adv.amount, 0)
      + coalesce(loan.total, 0),

    round(
      coalesce(ot.total_minutes, 0)::numeric
      * s.overtime_hourly_rate / 60, 2
    ),

    coalesce(ot.total_minutes, 0),
    coalesce(a.days, 0),
    extract(day FROM (p_month + interval '1 month - 1 day'))::integer,
    s.prorate_attendance,
    coalesce(adv.amount, 0),
    CASE WHEN hsv.has_versions THEN coalesce(sv.standard_deductions, 0) ELSE s.standard_deductions END,
    coalesce(loan.total, 0)

  FROM public.salary_structures s
  JOIN public.profiles p
    ON p.id = s.employee_id
   AND p.status = 'active'

  LEFT JOIN LATERAL (
    SELECT sum(o.minutes)::integer AS total_minutes
    FROM public.overtime_requests o
    WHERE o.employee_id = s.employee_id
      AND o.status = 'approved'
      AND o.settlement_type IN ('payment', 'none')
      AND o.work_date >= p_month
      AND o.work_date <
        (p_month + interval '1 month')::date
  ) ot ON true

  LEFT JOIN LATERAL (
    SELECT count(
      DISTINCT (a.clock_in AT TIME ZONE 'Asia/Kolkata')::date
    )::integer AS days
    FROM public.attendance_sessions a
    WHERE a.user_id = s.employee_id
      AND a.clock_in >=
        (p_month::timestamp AT TIME ZONE 'Asia/Kolkata')
      AND a.clock_in <
        ((p_month + interval '1 month')::timestamp
          AT TIME ZONE 'Asia/Kolkata')
  ) a ON true

  LEFT JOIN LATERAL (
    SELECT sum(
      least(
        l.monthly_installment,
        greatest(
          0,
          l.principal - coalesce((
            SELECT sum(lr.amount)
            FROM public.loan_repayments lr
            JOIN public.payroll_runs pr
              ON pr.id = lr.run_id
            WHERE lr.loan_id = l.id
              AND pr.status = 'approved'
              AND pr.pay_month < p_month
          ), 0)
        )
      )
    ) AS total
    FROM public.employee_loans l
    WHERE l.employee_id = s.employee_id
      AND l.start_month <= p_month
      AND l.status = 'active'
  ) loan ON true

  LEFT JOIN public.salary_advances adv
    ON adv.employee_id = s.employee_id
   AND adv.pay_month = p_month

  LEFT JOIN public.employee_daily_wage dw
    ON dw.employee_id = s.employee_id

  LEFT JOIN LATERAL (
    SELECT
      x.payable_days,
      x.weekly_off_days
    FROM public.payroll_paid_day_preview(p_month) x
    WHERE x.employee_id = s.employee_id
  ) pd ON true

  LEFT JOIN LATERAL (
    SELECT EXISTS (
      SELECT 1
      FROM public.salary_structure_versions v2
      WHERE v2.employee_id = s.employee_id
    ) AS has_versions
  ) hsv ON true

  LEFT JOIN LATERAL (
    SELECT
      sum(t.basic * t.days)::numeric / nullif(sum(t.days), 0) AS basic,
      sum(t.hra * t.days)::numeric / nullif(sum(t.days), 0) AS hra,
      sum(t.allowances * t.days)::numeric / nullif(sum(t.days), 0) AS allowances,
      sum(t.standard_deductions * t.days)::numeric / nullif(sum(t.days), 0) AS standard_deductions
    FROM (
      SELECT v.basic, v.hra, v.allowances, v.standard_deductions,
        (least(coalesce(lead(v.effective_from) OVER (ORDER BY v.effective_from) - 1,
                        (p_month + interval '1 month - 1 day')::date),
               (p_month + interval '1 month - 1 day')::date)
         - greatest(v.effective_from, p_month) + 1) AS days
      FROM public.salary_structure_versions v
      WHERE v.employee_id = s.employee_id
    ) t
    WHERE t.days > 0
  ) sv ON true
  CROSS JOIN LATERAL (
    SELECT CASE
      WHEN s.prorate_attendance THEN
        least(
          1::numeric,
          greatest(
            0::numeric,
            coalesce(pd.payable_days, 0::numeric)
              / extract(day FROM (p_month + interval '1 month - 1 day'))::numeric
          )
        )
      ELSE 1::numeric
    END AS ratio
  ) factor;

  IF EXISTS (
    SELECT 1
    FROM public.employee_daily_wage dw
    JOIN public.salary_structures s
      ON s.employee_id = dw.employee_id
    JOIN public.profiles p
      ON p.id = s.employee_id
     AND p.status = 'active'
    WHERE coalesce(dw.daily_rate, 0) > 0
      AND NOT EXISTS (
        SELECT 1
        FROM public.payroll_paid_day_preview(p_month) pd
        WHERE pd.employee_id = dw.employee_id
      )
  ) THEN
    RAISE EXCEPTION
      'Daily wage paid-day preview missing';
  END IF;

  RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.payroll_generate(date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_generate(date) TO authenticated;

-- 4. smarthr_comp_off_ledger(): convert adjustment timestamps in Asia/Kolkata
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
           (a.created_at AT TIME ZONE 'Asia/Kolkata')::date,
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
           -(CASE
               WHEN l.day_fraction = 0.50 THEN 0.50::numeric
               ELSE (l.end_date - l.start_date + 1)::numeric
             END),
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

-- 5. smarthr_my_comp_off_ledger(): convert adjustment timestamps in Asia/Kolkata
CREATE OR REPLACE FUNCTION public.smarthr_my_comp_off_ledger()
RETURNS TABLE (
  event_id text,
  event_type text,
  days numeric,
  event_date date,
  reason text,
  actor_name text,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_employee_id uuid := auth.uid();
BEGIN
  IF v_employee_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  RETURN QUERY
  SELECT q.event_id, q.event_type, q.days, q.event_date, q.reason, q.actor_name, q.created_at
  FROM (
    SELECT ('OT-' || c.id::text) AS event_id,
           'Credit'::text AS event_type,
           c.credit_days AS days,
           o.work_date AS event_date,
           COALESCE(o.reason, 'Approved OT settled as Comp Off') AS reason,
           COALESCE(ap.full_name, 'HR') AS actor_name,
           c.created_at
    FROM public.comp_off_credits c
    JOIN public.overtime_requests o ON o.id = c.overtime_request_id
    LEFT JOIN public.profiles ap ON ap.id = o.reviewer_id
    WHERE c.employee_id = v_employee_id
      AND o.status = 'approved'
      AND o.settlement_type = 'comp_off'

    UNION ALL

    SELECT ('ADJ-' || a.id::text),
           CASE WHEN a.adjustment_days > 0 THEN 'Manual credit' ELSE 'Manual deduction' END,
           a.adjustment_days,
           (a.created_at AT TIME ZONE 'Asia/Kolkata')::date,
           a.reason,
           COALESCE(ap.full_name, 'HR'),
           a.created_at
    FROM public.comp_off_balance_adjustments a
    LEFT JOIN public.profiles ap ON ap.id = a.adjusted_by
    WHERE a.employee_id = v_employee_id

    UNION ALL

    SELECT ('LEAVE-' || l.id::text),
           'Used'::text,
           -CASE
              WHEN l.day_fraction = 0.50 THEN 0.50::numeric
              ELSE (l.end_date - l.start_date + 1)::numeric
            END,
           l.start_date,
           COALESCE(l.reason, 'Approved Comp Off leave'),
           COALESCE(ap.full_name, 'HR'),
           COALESCE(l.reviewed_at, l.created_at)
    FROM public.leave_requests l
    LEFT JOIN public.profiles ap ON ap.id = l.reviewed_by
    WHERE l.employee_id = v_employee_id
      AND l.leave_type = 'comp_off'
      AND l.status = 'approved'
  ) q
  ORDER BY q.created_at DESC;
END;
$function$;

REVOKE ALL ON FUNCTION public.smarthr_my_comp_off_ledger() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.smarthr_my_comp_off_ledger() TO authenticated;

COMMIT;
