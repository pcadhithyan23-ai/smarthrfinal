-- SmartHr Phase 98: read-only final verification. No data is changed.

-- 1) Confirm November 2026 payroll run state.
SELECT id, pay_month, status, created_at
FROM public.payroll_runs
WHERE id = '8de16b3e-5212-4515-9e9c-4fc643883ae7';

-- 2) Inspect the specific approved but unlinked Incentive.
SELECT id, employee_id, kind, amount, period, mode, status, item_id
FROM public.payroll_extra_payments
WHERE id = 'f9c23b93-6369-40cb-b191-09cb15728ffa';

-- 3) Inspect payroll item for that employee in the approved November run.
SELECT pi.id, pi.employee_id, pi.bonus, pi.incentive, pi.arrears,
       pi.gross, pi.net, pr.status AS payroll_status
FROM public.payroll_items pi
JOIN public.payroll_runs pr ON pr.id = pi.run_id
WHERE pi.run_id = '8de16b3e-5212-4515-9e9c-4fc643883ae7'
  AND pi.employee_id = '9022eb2d-e390-4024-98b3-4e37e2b9a10d';

-- 4) Verify extra-payment grouping; Separate rows must not be linked to salary.
SELECT kind, mode, status, COUNT(*) AS records,
       COALESCE(SUM(amount), 0) AS amount,
       COUNT(*) FILTER (WHERE item_id IS NOT NULL) AS linked_records
FROM public.payroll_extra_payments
WHERE (kind = 'Bonus' AND mode = 'Separate' AND status = 'Paid')
   OR (kind = 'Incentive' AND mode = 'Separate' AND status = 'Paid')
   OR (kind = 'Incentive' AND mode = 'With salary' AND status = 'Approved')
GROUP BY kind, mode, status
ORDER BY kind, mode, status;
