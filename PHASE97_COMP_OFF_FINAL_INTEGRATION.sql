-- SmartHr Phase 97: Comp Off final integration security hardening
-- Run AFTER Phase 90, 91, 92 and 93 migrations.
-- This migration closes the PUBLIC EXECUTE grant gap on Phase 90 RPCs.
-- It does not alter Comp Off balances, credits, leave requests or adjustment history.

BEGIN;

REVOKE ALL ON FUNCTION public.smarthr_comp_off_balance(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.smarthr_comp_off_balance(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.smarthr_comp_off_balance(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.smarthr_adjust_comp_off_balance(uuid,numeric,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.smarthr_adjust_comp_off_balance(uuid,numeric,text) FROM anon;
GRANT EXECUTE ON FUNCTION public.smarthr_adjust_comp_off_balance(uuid,numeric,text) TO authenticated;

REVOKE ALL ON FUNCTION public.smarthr_comp_off_adjustment_history(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.smarthr_comp_off_adjustment_history(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.smarthr_comp_off_adjustment_history(uuid) TO authenticated;

COMMIT;

-- Final read-only integration checks.
WITH expected AS (
  SELECT *
  FROM (VALUES
    ('smarthr_comp_off_balance', 'uuid'),
    ('smarthr_adjust_comp_off_balance', 'uuid, numeric, text'),
    ('smarthr_comp_off_adjustment_history', 'uuid'),
    ('smarthr_comp_off_ledger', 'date, date, uuid'),
    ('smarthr_my_comp_off_ledger', ''),
    ('smarthr_comp_off_balance_overview', '')
  ) AS v(function_name, arg_types)
),
resolved AS (
  SELECT e.function_name,
         CASE e.function_name
           WHEN 'smarthr_comp_off_balance'
             THEN to_regprocedure('public.smarthr_comp_off_balance(uuid)')
           WHEN 'smarthr_adjust_comp_off_balance'
             THEN to_regprocedure('public.smarthr_adjust_comp_off_balance(uuid,numeric,text)')
           WHEN 'smarthr_comp_off_adjustment_history'
             THEN to_regprocedure('public.smarthr_comp_off_adjustment_history(uuid)')
           WHEN 'smarthr_comp_off_ledger'
             THEN to_regprocedure('public.smarthr_comp_off_ledger(date,date,uuid)')
           WHEN 'smarthr_my_comp_off_ledger'
             THEN to_regprocedure('public.smarthr_my_comp_off_ledger()')
           WHEN 'smarthr_comp_off_balance_overview'
             THEN to_regprocedure('public.smarthr_comp_off_balance_overview()')
         END AS function_oid
  FROM expected e
),
checks AS (
  SELECT '01' AS check_no,
         'All six Comp Off RPC functions exist' AS item,
         (SELECT COUNT(*) = 6 AND bool_and(function_oid IS NOT NULL) FROM resolved) AS passed
  UNION ALL
  SELECT '02',
         'Anon cannot execute any Comp Off RPC',
         (SELECT COUNT(*) = 6 AND bool_and(NOT has_function_privilege('anon', function_oid, 'EXECUTE'))
          FROM resolved WHERE function_oid IS NOT NULL)
  UNION ALL
  SELECT '03',
         'Authenticated can execute all Comp Off RPCs',
         (SELECT COUNT(*) = 6 AND bool_and(has_function_privilege('authenticated', function_oid, 'EXECUTE'))
          FROM resolved WHERE function_oid IS NOT NULL)
  UNION ALL
  SELECT '04',
         'All six RPCs use SECURITY DEFINER',
         (SELECT COUNT(*) = 6 AND bool_and(p.prosecdef)
          FROM resolved r JOIN pg_proc p ON p.oid = r.function_oid)
  UNION ALL
  SELECT '05',
         'All six RPCs pin search_path',
         (SELECT COUNT(*) = 6 AND bool_and(
            EXISTS (
              SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::text[])) cfg
              WHERE cfg LIKE 'search_path=%'
            )
          )
          FROM resolved r JOIN pg_proc p ON p.oid = r.function_oid)
  UNION ALL
  SELECT '06',
         'Manual adjustment ledger RLS is enabled',
         COALESCE((SELECT c.relrowsecurity
                   FROM pg_class c
                   WHERE c.oid = to_regclass('public.comp_off_balance_adjustments')), false)
  UNION ALL
  SELECT '07',
         'Comp Off credit and leave guard triggers are enabled',
         (SELECT COUNT(*) = 2
          FROM pg_trigger
          WHERE NOT tgisinternal AND tgenabled <> 'D'
            AND tgname IN ('trg_smarthr_comp_off_credit',
                           'trg_smarthr_comp_off_leave_guard'))
)
SELECT check_no, item,
       CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks
ORDER BY check_no;

-- Diagnostic: effective EXECUTE privileges after hardening.
SELECT p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'smarthr_comp_off_balance',
    'smarthr_adjust_comp_off_balance',
    'smarthr_comp_off_adjustment_history',
    'smarthr_comp_off_ledger',
    'smarthr_my_comp_off_ledger',
    'smarthr_comp_off_balance_overview'
  )
ORDER BY p.proname;
