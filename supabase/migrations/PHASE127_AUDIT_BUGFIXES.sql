-- SmartHr Version 0.8.2 | Phase 127: Audit Bugfixes (OT Pay Settlement, Half-Day My Comp Off Ledger, Weekly Off RLS)
-- Safe & idempotent: run once in Supabase SQL Editor.

BEGIN;

-- 1. Fix payroll_generate so approved overtime with settlement_type = 'none' ("No Comp Off (OT only)")
--    or legacy 'payment' is paid in payroll (while 'comp_off' continues to credit Comp Off only).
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

  IF p_month > date_trunc('month', current_date)::date THEN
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
      ELSE round(coalesce(sv.basic, s.basic) * factor.ratio, 2)
    END,

    CASE WHEN dw.employee_id IS NOT NULL AND coalesce(dw.daily_rate, 0) > 0
      THEN 0 ELSE round(coalesce(sv.hra, s.hra) * factor.ratio, 2)
    END,

    CASE WHEN dw.employee_id IS NOT NULL AND coalesce(dw.daily_rate, 0) > 0
      THEN 0 ELSE round(coalesce(sv.allowances, s.allowances) * factor.ratio, 2)
    END,

    coalesce(sv.standard_deductions, s.standard_deductions)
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
    coalesce(sv.standard_deductions, s.standard_deductions),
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

-- 2. Fix smarthr_my_comp_off_ledger() to account for 0.50 half-day Comp Off leaves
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
           a.created_at::date,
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

-- 3. Allow Shifts & Attendance Management roles to read employee_weekly_off consistently
DO $$
BEGIN
  IF to_regclass('public.employee_weekly_off') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS employee_weekly_off_read ON public.employee_weekly_off';
    EXECUTE $pol$
      CREATE POLICY employee_weekly_off_read ON public.employee_weekly_off FOR SELECT TO authenticated
      USING (
        employee_id = (SELECT auth.uid())
        OR public.has_any_module_access(ARRAY['Shifts','Attendance Management','Employees','Reports','Payroll'])
      )
    $pol$;
  END IF;
END $$;

COMMIT;
