-- SmartHr Phase 95: Comp Off final validation (READ-ONLY)
-- Run AFTER Phase 90, 91, 92 and 93 migrations.
-- This script does not create, alter, update or delete any data.

WITH checks AS (
  SELECT '01' AS check_no, 'comp_off_credits table' AS item,
         (to_regclass('public.comp_off_credits') IS NOT NULL) AS passed,
         'Required OT Comp Off credit ledger exists' AS details
  UNION ALL
  SELECT '02', 'overtime_requests.comp_off_credit_days column',
         EXISTS (
           SELECT 1 FROM information_schema.columns
           WHERE table_schema='public' AND table_name='overtime_requests'
             AND column_name='comp_off_credit_days'
         ), 'Required for HR-selected 0.5 / 1.0 day credit'
  UNION ALL
  SELECT '03', 'comp_off_balance_adjustments table',
         (to_regclass('public.comp_off_balance_adjustments') IS NOT NULL),
         'Separate manual adjustment ledger exists'
  UNION ALL
  SELECT '04', 'Manual adjustment table RLS enabled',
         COALESCE((SELECT c.relrowsecurity FROM pg_class c
                   WHERE c.oid=to_regclass('public.comp_off_balance_adjustments')), false),
         'Direct table access should remain protected'
  UNION ALL
  SELECT '05', 'smarthr_comp_off_balance(uuid)',
         (to_regprocedure('public.smarthr_comp_off_balance(uuid)') IS NOT NULL),
         'Employee balance RPC exists'
  UNION ALL
  SELECT '06', 'smarthr_adjust_comp_off_balance(uuid,numeric,text)',
         (to_regprocedure('public.smarthr_adjust_comp_off_balance(uuid,numeric,text)') IS NOT NULL),
         'HR manual adjustment RPC exists'
  UNION ALL
  SELECT '07', 'smarthr_comp_off_ledger(date,date,uuid)',
         (to_regprocedure('public.smarthr_comp_off_ledger(date,date,uuid)') IS NOT NULL),
         'HR history and report RPC exists'
  UNION ALL
  SELECT '08', 'smarthr_my_comp_off_ledger()',
         (to_regprocedure('public.smarthr_my_comp_off_ledger()') IS NOT NULL),
         'Employee self-service ledger RPC exists'
  UNION ALL
  SELECT '09', 'smarthr_comp_off_balance_overview()',
         (to_regprocedure('public.smarthr_comp_off_balance_overview()') IS NOT NULL),
         'HR organization overview RPC exists'
  UNION ALL
  SELECT '10', 'OT Comp Off credit trigger',
         EXISTS (SELECT 1 FROM pg_trigger
                 WHERE tgname='trg_smarthr_comp_off_credit' AND NOT tgisinternal),
         'Approved OT settlement updates Comp Off credits'
  UNION ALL
  SELECT '11', 'Comp Off leave guard trigger',
         EXISTS (SELECT 1 FROM pg_trigger
                 WHERE tgname='trg_smarthr_comp_off_leave_guard' AND NOT tgisinternal),
         'Approved Comp Off leave is balance-checked'
)
SELECT check_no, item,
       CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result,
       details
FROM checks
ORDER BY check_no;

-- Optional summary: all 11 checks must show PASS before proceeding.
