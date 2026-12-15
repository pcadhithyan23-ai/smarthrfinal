-- SmartHr Phase 96: Comp Off Security & Permissions Audit (READ-ONLY)
-- Run AFTER Phase 90-93 migrations. Phase 95 should show 11/11 PASS.
-- This script only inspects catalog metadata and effective privileges.
-- It does not modify schema, policies, grants, employee records or balances.

WITH fn AS (
  SELECT p.oid,
         n.nspname,
         p.proname,
         pg_get_function_identity_arguments(p.oid) AS identity_args,
         p.prosecdef AS security_definer,
         p.proconfig,
         p.proacl,
         p.proowner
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
),
checks AS (
  SELECT '01' AS check_no,
         'All required Comp Off RPC functions exist' AS item,
         (SELECT COUNT(*) = 6 FROM fn) AS passed,
         'Expected 6 RPC functions; found ' || (SELECT COUNT(*)::text FROM fn) AS details
  UNION ALL
  SELECT '02', 'All Comp Off RPC functions use SECURITY DEFINER',
         (SELECT COUNT(*) = 6 AND bool_and(security_definer) FROM fn),
         'SECURITY DEFINER is required for the controlled server-side access pattern'
  UNION ALL
  SELECT '03', 'All Comp Off RPC functions pin search_path',
         (SELECT COUNT(*) = 6 AND bool_and(
            EXISTS (
              SELECT 1 FROM unnest(COALESCE(proconfig, ARRAY[]::text[])) cfg
              WHERE cfg LIKE 'search_path=%'
            )
          ) FROM fn),
         'Each function should set an explicit search_path; inspect definitions if FAIL'
  UNION ALL
  SELECT '04', 'Anon cannot EXECUTE any Comp Off RPC (including PUBLIC inheritance)',
         (SELECT COUNT(*) = 6 AND bool_and(
            NOT has_function_privilege('anon', oid, 'EXECUTE')
          ) FROM fn),
         'Checks effective privileges, including grants inherited through PUBLIC'
  UNION ALL
  SELECT '05', 'Comp Off RPCs are executable by authenticated',
         (SELECT COUNT(*) = 6 AND bool_and(
            has_function_privilege('authenticated', oid, 'EXECUTE')
          ) FROM fn),
         'Authenticated users invoke RPCs; each RPC must enforce role/ownership internally'
  UNION ALL
  SELECT '06', 'Manual adjustment ledger has RLS enabled',
         COALESCE((
           SELECT c.relrowsecurity
           FROM pg_class c
           WHERE c.oid = to_regclass('public.comp_off_balance_adjustments')
         ), false),
         'comp_off_balance_adjustments must remain protected by RLS'
  UNION ALL
  SELECT '07', 'Manual adjustment ledger has no direct client policies',
         NOT EXISTS (
           SELECT 1 FROM pg_policies
           WHERE schemaname = 'public'
             AND tablename = 'comp_off_balance_adjustments'
         ),
         'Expected no direct table policies; controlled access is through SECURITY DEFINER RPCs'
  UNION ALL
  SELECT '08', 'Anon has no direct table privileges on adjustment ledger',
         CASE WHEN to_regclass('public.comp_off_balance_adjustments') IS NULL THEN false
              ELSE NOT (
                has_table_privilege('anon', 'public.comp_off_balance_adjustments', 'SELECT')
                OR has_table_privilege('anon', 'public.comp_off_balance_adjustments', 'INSERT')
                OR has_table_privilege('anon', 'public.comp_off_balance_adjustments', 'UPDATE')
                OR has_table_privilege('anon', 'public.comp_off_balance_adjustments', 'DELETE')
              ) END,
         'Anonymous role should have no direct SELECT/INSERT/UPDATE/DELETE privileges'
  UNION ALL
  SELECT '09', 'Comp Off security functions reject unauthorized roles in source',
         (SELECT
            position('has_hr_role' in pg_get_functiondef(oid)) > 0
            FROM pg_proc
            WHERE oid = to_regprocedure('public.smarthr_adjust_comp_off_balance(uuid,numeric,text)')
         )
         AND
         (SELECT
            position('has_hr_role' in pg_get_functiondef(oid)) > 0
            FROM pg_proc
            WHERE oid = to_regprocedure('public.smarthr_comp_off_ledger(date,date,uuid)')
         )
         AND
         (SELECT
            position('has_hr_role' in pg_get_functiondef(oid)) > 0
            FROM pg_proc
            WHERE oid = to_regprocedure('public.smarthr_comp_off_balance_overview()')
         ),
         'Adjustment, HR ledger and overview definitions should check HR role'
  UNION ALL
  SELECT '10', 'Employee ledger is bound to auth.uid()',
         COALESCE((
           SELECT position('auth.uid()' in pg_get_functiondef(oid)) > 0
           FROM pg_proc
           WHERE oid = to_regprocedure('public.smarthr_my_comp_off_ledger()')
         ), false),
         'Employee self-service ledger should derive employee identity from the session'
  UNION ALL
  SELECT '11', 'Comp Off credit and leave guard triggers remain enabled',
         (
           SELECT COUNT(*) = 2
           FROM pg_trigger
           WHERE NOT tgisinternal
             AND tgenabled <> 'D'
             AND tgname IN ('trg_smarthr_comp_off_credit',
                            'trg_smarthr_comp_off_leave_guard')
         ),
         'Both required triggers should exist and not be disabled'
)
SELECT check_no, item,
       CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result,
       details
FROM checks
ORDER BY check_no;

-- Diagnostic detail: function grants and security configuration.
-- Review if any check above fails.
SELECT
  p.proname AS function_name,
  pg_get_function_identity_arguments(p.oid) AS arguments,
  p.prosecdef AS security_definer,
  p.proconfig AS function_settings,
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

-- Diagnostic detail: table policies, if any.
SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename = 'comp_off_balance_adjustments'
ORDER BY policyname;
