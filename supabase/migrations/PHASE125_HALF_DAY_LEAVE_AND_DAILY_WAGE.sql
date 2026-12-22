-- SmartHR Phase 125: Half-Day Leave (0.5 day) & Daily-Wage Present-Only Salary
-- Covers:
--   1. Half-day leave columns on `public.leave_requests`:
--      - `day_fraction` (`1.00` = Full day, `0.50` = Half day)
--      - `half_day_period` (`'first_half'` | `'second_half'` when `day_fraction = 0.50`, NULL otherwise)
--   2. Updated `submit_leave` supporting full-day and single-date half-day requests
--      with non-overlapping half validation.
--   3. Updated `smarthr_comp_off_balance`, `smarthr_comp_off_ledger`, and
--      `smarthr_comp_off_balance_overview` so 0.50 Comp Off leave uses 0.50 days.
--   4. Updated `payroll_paid_day_preview` & `payroll_generate`:
--      - Fixed Monthly Salary: counts Present + Weekly Off + Paid Holiday + Paid Leave,
--        deducting absent days and Unpaid Leave (supporting 0.50 half-day fractions).
--      - Daily Wage Employees (`daily_rate > 0`): pays ONLY for Present days
--        (`daily_rate * present_days`, deducting 0.50 if an approved unpaid half-day leave
--        applies on a worked day); unworked Weekly Off / Holiday / Leave = 0.
--
-- Idempotent and safe to run repeatedly in Supabase SQL Editor.

BEGIN;

-- =====================================================================
-- 1. Leave Requests Schema Support for Half-Day Leaves
-- =====================================================================

ALTER TABLE public.leave_requests
  ADD COLUMN IF NOT EXISTS day_fraction numeric(3,2) NOT NULL DEFAULT 1.00,
  ADD COLUMN IF NOT EXISTS half_day_period text;

ALTER TABLE public.leave_requests
  DROP CONSTRAINT IF EXISTS chk_leave_day_fraction;

ALTER TABLE public.leave_requests
  ADD CONSTRAINT chk_leave_day_fraction
  CHECK (day_fraction IN (0.50, 1.00));

ALTER TABLE public.leave_requests
  DROP CONSTRAINT IF EXISTS chk_leave_half_day_period;

ALTER TABLE public.leave_requests
  ADD CONSTRAINT chk_leave_half_day_period
  CHECK (
    (day_fraction = 1.00 AND half_day_period IS NULL)
    OR (day_fraction = 0.50 AND half_day_period IN ('first_half', 'second_half'))
  );

-- =====================================================================
-- 2. submit_leave with Half-Day Support
-- =====================================================================

DROP FUNCTION IF EXISTS public.submit_leave(text, date, date, text);
DROP FUNCTION IF EXISTS public.submit_leave(text, date, date, text, numeric, text);

CREATE OR REPLACE FUNCTION public.submit_leave(
  p_type text,
  p_start date,
  p_end date,
  p_reason text,
  p_day_fraction numeric DEFAULT 1.00,
  p_half_day_period text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
  v_fraction numeric(3,2) := round(coalesce(p_day_fraction, 1.00), 2);
  v_period text := nullif(lower(btrim(coalesce(p_half_day_period, ''))), '');
BEGIN
  IF NOT public.is_active_member() THEN
    RAISE EXCEPTION 'Inactive account';
  END IF;

  IF p_type NOT IN ('casual', 'sick', 'earned', 'unpaid', 'comp_off') THEN
    RAISE EXCEPTION 'Invalid leave type';
  END IF;

  IF p_start IS NULL OR p_end IS NULL OR p_end < p_start OR p_end > p_start + 90 THEN
    RAISE EXCEPTION 'Invalid date range';
  END IF;

  IF length(trim(coalesce(p_reason, ''))) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'Reason must contain 3 to 1000 characters';
  END IF;

  IF v_fraction NOT IN (0.50, 1.00) THEN
    RAISE EXCEPTION 'Leave day fraction must be 0.50 (half day) or 1.00 (full day)';
  END IF;

  IF v_fraction = 0.50 THEN
    IF p_start <> p_end THEN
      RAISE EXCEPTION 'Half-day leave can only be requested for a single date';
    END IF;
    v_period := coalesce(v_period, 'first_half');
    IF v_period NOT IN ('first_half', 'second_half') THEN
      RAISE EXCEPTION 'Invalid half-day period (use first_half or second_half)';
    END IF;

    IF EXISTS (
      SELECT 1
        FROM public.leave_requests l
       WHERE l.employee_id = auth.uid()
         AND l.status IN ('pending', 'approved')
         AND l.start_date <= p_start
         AND l.end_date >= p_start
         AND (
           coalesce(l.day_fraction, 1.00) = 1.00
           OR l.half_day_period = v_period
         )
    ) THEN
      RAISE EXCEPTION 'Overlapping leave request for that date and session';
    END IF;
  ELSE
    v_period := NULL;
    IF EXISTS (
      SELECT 1
        FROM public.leave_requests l
       WHERE l.employee_id = auth.uid()
         AND l.status IN ('pending', 'approved')
         AND l.start_date <= p_end
         AND l.end_date >= p_start
    ) THEN
      RAISE EXCEPTION 'Overlapping leave request';
    END IF;
  END IF;

  INSERT INTO public.leave_requests (
    employee_id,
    leave_type,
    start_date,
    end_date,
    reason,
    day_fraction,
    half_day_period
  )
  VALUES (
    auth.uid(),
    p_type,
    p_start,
    p_end,
    trim(p_reason),
    v_fraction,
    v_period
  )
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.submit_leave(text, date, date, text, numeric, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_leave(text, date, date, text, numeric, text) TO authenticated;

-- =====================================================================
-- 3. Comp Off Functions: Support 0.50 Half-Day Comp Off Usage
-- =====================================================================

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

  SELECT COALESCE(SUM(
    CASE
      WHEN l.day_fraction = 0.50 THEN 0.50::numeric
      ELSE (l.end_date - l.start_date + 1)::numeric
    END
  ), 0) INTO v_used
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
           COALESCE(SUM(
             CASE
               WHEN l.day_fraction = 0.50 THEN 0.50::numeric
               ELSE (l.end_date - l.start_date + 1)::numeric
             END
           ), 0)::numeric AS total_used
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
  WHERE p.status = 'active'
  ORDER BY COALESCE(p.full_name, 'Unnamed employee');
END;
$function$;

-- =====================================================================
-- 4. Paid-Day Preview & Payroll Generation:
--    - Fixed Salary: Weekly Off + Paid Holiday + Paid Leave + Present (with 0.50 half-days)
--    - Daily Wage: Present days only (`daily_rate * present_days`)
-- =====================================================================

DROP FUNCTION IF EXISTS public.payroll_paid_day_preview(date);

CREATE OR REPLACE FUNCTION public.payroll_paid_day_preview(p_month date)
RETURNS TABLE (
  employee_id uuid,
  attended_days integer,
  weekly_off_days integer,
  holiday_days integer,
  paid_leave_days numeric,
  unpaid_leave_days numeric,
  payable_days numeric,
  expected_work_days integer
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_month_days integer;
BEGIN
  IF NOT public.has_any_module_access(ARRAY['Payroll', 'Reports']) THEN
    RAISE EXCEPTION 'HR access required';
  END IF;
  IF p_month IS NULL OR p_month <> date_trunc('month', p_month)::date THEN
    RAISE EXCEPTION 'Use first day of month';
  END IF;

  v_month_days := extract(day FROM (p_month + interval '1 month - 1 day'))::integer;

  RETURN QUERY
  WITH days AS (
    SELECT g::date AS d
    FROM generate_series(
      p_month::timestamp,
      (p_month + interval '1 month - 1 day')::timestamp,
      interval '1 day'
    ) g
  ), employees AS (
    SELECT
      s.employee_id AS uid,
      er.branch_id AS branch,
      (dw.employee_id IS NOT NULL AND coalesce(dw.daily_rate, 0) > 0) AS is_daily_wage
    FROM public.salary_structures s
    JOIN public.profiles p ON p.id = s.employee_id AND p.status = 'active'
    LEFT JOIN public.employee_records er ON er.user_id = s.employee_id
    LEFT JOIN public.employee_daily_wage dw ON dw.employee_id = s.employee_id
  ), classified AS (
    SELECT
      e.uid,
      e.is_daily_wage,
      d.d,
      EXISTS (
        SELECT 1
        FROM public.attendance_sessions a
        WHERE a.user_id = e.uid
          AND (a.clock_in AT TIME ZONE 'Asia/Kolkata')::date = d.d
      ) AS present,
      EXISTS (
        SELECT 1
        FROM public.employee_weekly_off w
        WHERE w.employee_id = e.uid
          AND extract(isodow FROM d.d)::integer = ANY (w.weekdays)
      ) AS weekly,
      EXISTS (
        SELECT 1
        FROM public.holidays h
        WHERE h.holiday_date = d.d
          AND NOT coalesce(h.is_optional, false)
          AND (h.branch_id IS NULL OR h.branch_id = e.branch)
      ) AS holiday,
      LEAST(1::numeric, COALESCE((
        SELECT SUM(coalesce(l.day_fraction, 1.00))
        FROM public.leave_requests l
        JOIN public.leave_type_policy pol ON pol.leave_type = l.leave_type
        WHERE l.employee_id = e.uid
          AND l.status = 'approved'
          AND pol.is_paid
          AND d.d BETWEEN l.start_date AND l.end_date
      ), 0::numeric)) AS paid_leave_amt,
      LEAST(1::numeric, COALESCE((
        SELECT SUM(coalesce(l.day_fraction, 1.00))
        FROM public.leave_requests l
        JOIN public.leave_type_policy pol ON pol.leave_type = l.leave_type
        WHERE l.employee_id = e.uid
          AND l.status = 'approved'
          AND NOT pol.is_paid
          AND d.d BETWEEN l.start_date AND l.end_date
      ), 0::numeric)) AS unpaid_leave_amt
    FROM employees e
    CROSS JOIN days d
  )
  SELECT
    c.uid,
    COUNT(*) FILTER (WHERE c.present)::integer AS attended_days,
    CASE
      WHEN c.is_daily_wage THEN 0
      ELSE COUNT(*) FILTER (WHERE NOT c.present AND c.weekly)::integer
    END AS weekly_off_days,
    CASE
      WHEN c.is_daily_wage THEN 0
      ELSE COUNT(*) FILTER (WHERE NOT c.present AND NOT c.weekly AND c.holiday)::integer
    END AS holiday_days,
    CASE
      WHEN c.is_daily_wage THEN 0::numeric
      ELSE round(COALESCE(SUM(
        CASE
          WHEN NOT c.present AND NOT c.weekly AND NOT c.holiday THEN c.paid_leave_amt
          ELSE 0::numeric
        END
      ), 0::numeric), 2)
    END AS paid_leave_days,
    round(COALESCE(SUM(
      CASE
        WHEN c.is_daily_wage THEN
          CASE WHEN c.present THEN c.unpaid_leave_amt ELSE 0::numeric END
        WHEN NOT c.weekly AND NOT c.holiday THEN c.unpaid_leave_amt
        ELSE 0::numeric
      END
    ), 0::numeric), 2) AS unpaid_leave_days,
    round(COALESCE(SUM(
      CASE
        WHEN c.is_daily_wage THEN
          CASE
            WHEN c.present THEN GREATEST(0::numeric, 1::numeric - c.unpaid_leave_amt)
            ELSE 0::numeric
          END
        ELSE
          CASE
            WHEN c.present THEN GREATEST(0::numeric, 1::numeric - c.unpaid_leave_amt)
            WHEN c.weekly OR c.holiday THEN 1::numeric
            ELSE c.paid_leave_amt
          END
      END
    ), 0::numeric), 2) AS payable_days,
    v_month_days AS expected_work_days
  FROM classified c
  GROUP BY c.uid, c.is_daily_wage;
END;
$function$;

REVOKE ALL ON FUNCTION public.payroll_paid_day_preview(date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_paid_day_preview(date) TO authenticated;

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
      AND o.settlement_type = 'payment'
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

COMMIT;
