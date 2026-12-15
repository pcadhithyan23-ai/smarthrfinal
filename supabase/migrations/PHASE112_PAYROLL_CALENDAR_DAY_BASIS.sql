-- SmartHr v0.6.2 - Phase 112: salary is divided by the REAL calendar days of the month.
-- NOT EXECUTED by the author (no database available). Run on a staging copy first.
-- Written against the LIVE payroll_generate / payroll_paid_day_preview definitions
-- that were exported from the SmartHr Supabase project on 2026-12-13.
--
-- What the live payroll_generate does today (fixed-salary employees):
--     ratio = (payable_days - weekly_off_days) / salary_structures.expected_work_days
--   i.e. a "working days" basis (e.g. 26). An absent day costs salary/26, and the
--   result is only right if expected_work_days equals the real number of working
--   days of that month (it is a fixed number set per employee).
--
-- Requested rule: actual calendar days (28/29/30/31) as the divisor; deduct ONLY
-- absent days and unpaid leave; never deduct weekly offs, paid leave, paid holidays.
-- payable_days (present + weekly off + paid holiday + paid leave) already follows
-- that rule, so the new ratio is simply:
--     ratio = payable_days / days_in_month        (capped between 0 and 1)
--
-- This migration patches the LIVE function text, so every other live rule is kept
-- (overtime settlement filter, loans, advances, daily wage, ...). It changes only:
--   payroll_generate:
--     1. ratio -> payable_days / days in month
--     2. expected_work_days stored on each payroll item -> days in month
--   payroll_paid_day_preview:
--     3. returned expected_work_days -> days in month (display value only)
-- Daily-wage employees are not touched. If a live function does not contain the
-- expected text the migration stops with an error and changes nothing. Re-running
-- it is safe (already patched = no-op).
--
-- BEFORE RUNNING: save the two function definitions you exported (payroll_generate
-- and payroll_paid_day_preview) in a text file. Running those CREATE OR REPLACE
-- statements again restores the original behaviour.

BEGIN;

DO $$
DECLARE
  v_def  text;
  v_new  text;
  v_days text := 'extract(day from (p_month + interval ''1 month - 1 day''))';
BEGIN
  -- ---- payroll_generate -------------------------------------------------
  v_def := pg_get_functiondef('public.payroll_generate(date)'::regprocedure);

  IF position('payable_days, 0)::numeric / extract(day from (p_month' IN v_def) > 0 THEN
    RAISE NOTICE 'payroll_generate already patched';
  ELSE
    -- 1. ratio
    v_new := regexp_replace(
      v_def,
      '\(\s*coalesce\(pd\.payable_days,\s*0\)\s*-\s*coalesce\(pd\.weekly_off_days,\s*0\)\s*\)::numeric\s*/\s*nullif\(s\.expected_work_days,\s*0\)',
      'coalesce(pd.payable_days, 0)::numeric / ' || v_days || '::numeric'
    );
    IF v_new = v_def THEN
      RAISE EXCEPTION 'payroll_generate ratio text was not found. Send the definition again before patching.';
    END IF;
    -- 2. expected_work_days stored on the payroll item
    v_def := v_new;
    v_new := regexp_replace(
      v_def,
      'coalesce\(a\.days,\s*0\),(\s*)s\.expected_work_days,(\s*)s\.prorate_attendance',
      'coalesce(a.days, 0),\1' || v_days || '::integer,\2s.prorate_attendance'
    );
    IF v_new = v_def THEN
      RAISE EXCEPTION 'payroll_generate item-insert text was not found. Send the definition again before patching.';
    END IF;
    EXECUTE v_new;
    RAISE NOTICE 'payroll_generate patched to calendar-day basis';
  END IF;

  -- ---- payroll_paid_day_preview (display value only) --------------------
  v_def := pg_get_functiondef('public.payroll_paid_day_preview(date)'::regprocedure);
  IF position(v_days || '::integer' IN v_def) > 0 THEN
    RAISE NOTICE 'payroll_paid_day_preview already patched';
  ELSE
    v_new := regexp_replace(v_def, 'c\.expected(\s+)from classified', v_days || '::integer\1from classified');
    IF v_new = v_def THEN
      RAISE EXCEPTION 'payroll_paid_day_preview text was not found. Send the definition again before patching.';
    END IF;
    EXECUTE v_new;
    RAISE NOTICE 'payroll_paid_day_preview patched';
  END IF;
END $$;

COMMIT;
