-- SmartHr Phase 74: payroll review gate and draft preservation
-- Run in staging first. No existing payroll runs or items are deleted.
-- Existing approved payrolls remain approved. This gate applies to future approvals.
BEGIN;
ALTER TABLE public.payroll_runs ADD COLUMN IF NOT EXISTS reviewed_at timestamptz;
ALTER TABLE public.payroll_runs ADD COLUMN IF NOT EXISTS reviewed_by uuid;

CREATE OR REPLACE FUNCTION public.payroll_invalidate_review_on_item_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $body$
DECLARE v_run uuid;
BEGIN
  v_run := CASE WHEN TG_OP='DELETE' THEN OLD.run_id ELSE NEW.run_id END;
  UPDATE public.payroll_runs SET reviewed_at=NULL, reviewed_by=NULL
  WHERE id=v_run AND status='draft' AND reviewed_at IS NOT NULL;
  RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END;
$body$;
DROP TRIGGER IF EXISTS trg_payroll_item_review_invalidate ON public.payroll_items;
CREATE TRIGGER trg_payroll_item_review_invalidate
AFTER INSERT OR UPDATE OR DELETE ON public.payroll_items
FOR EACH ROW EXECUTE FUNCTION public.payroll_invalidate_review_on_item_change();

CREATE OR REPLACE FUNCTION public.payroll_mark_reviewed(p_run uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $body$
DECLARE v_count integer;
BEGIN
  IF NOT public.has_hr_role() THEN RAISE EXCEPTION 'HR access required'; END IF;
  SELECT count(*) INTO v_count FROM public.payroll_items WHERE run_id=p_run;
  IF v_count=0 THEN RAISE EXCEPTION 'No employee salaries to review'; END IF;
  IF EXISTS (SELECT 1 FROM public.payroll_items WHERE run_id=p_run AND
    (gross IS NULL OR net IS NULL OR deductions IS NULL OR net < 0 OR gross < 0
     OR abs((gross-deductions)-net)>0.02)) THEN
    RAISE EXCEPTION 'Resolve salary calculation discrepancies before review';
  END IF;
  UPDATE public.payroll_runs SET reviewed_at=now(),reviewed_by=auth.uid()
    WHERE id=p_run AND status='draft';
  IF NOT FOUND THEN RAISE EXCEPTION 'Only draft payroll can be reviewed'; END IF;
END;
$body$;
REVOKE ALL ON FUNCTION public.payroll_mark_reviewed(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.payroll_mark_reviewed(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.payroll_generate(p_month date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
 if not public.has_hr_role() then raise exception 'HR access required'; end if;
 if p_month is null or p_month<>date_trunc('month',p_month)::date then raise exception 'Use first day of month'; end if;
 if p_month>date_trunc('month',current_date)::date then raise exception 'Future payroll not allowed'; end if;
 insert into public.payroll_runs(pay_month,created_by) values(p_month,auth.uid()) on conflict(pay_month) do nothing;
 select id into v_id from public.payroll_runs where pay_month=p_month for update;
 if (select status from public.payroll_runs where id=v_id)='approved' then raise exception 'Approved payroll is locked'; end if;
 if exists(select 1 from public.payroll_items where run_id=v_id) then
   raise exception 'Draft payroll already contains salary records. Review the existing draft; regeneration is blocked to protect adjustments.';
 end if;
 delete from public.payroll_items where run_id=v_id;
 insert into public.payroll_items(run_id,employee_id,basic,hra,allowances,deductions,overtime_pay,approved_overtime_minutes,attended_days,expected_work_days,attendance_prorated,advance_deduction,other_deduction,loan_deduction)
 select v_id,s.employee_id,
   case when dw.employee_id is not null then round(dw.daily_rate * least(coalesce(paid.payable_days,0),extract(day from (p_month + interval '1 month - 1 day'))::integer),2) else round(s.basic*factor.ratio,2) end,
   case when dw.employee_id is not null then 0 else round(s.hra*factor.ratio,2) end,
   case when dw.employee_id is not null then 0 else round(s.allowances*factor.ratio,2) end,
   s.standard_deductions+coalesce(adv.amount,0)+coalesce(loan.total,0),
   round(coalesce(ot.total_minutes,0)::numeric*s.overtime_hourly_rate/60,2),
   coalesce(ot.total_minutes,0),coalesce(a.days,0),s.expected_work_days,s.prorate_attendance,
   coalesce(adv.amount,0),s.standard_deductions,coalesce(loan.total,0)
 from public.salary_structures s
 join public.profiles p on p.id=s.employee_id and p.status='active'
 left join lateral (
   select sum(o.minutes)::integer total_minutes from public.overtime_requests o
   where o.employee_id=s.employee_id and o.status='approved'
   and o.work_date>=p_month and o.work_date<(p_month+interval '1 month')::date
 ) ot on true
 left join lateral (
   select count(distinct (a.clock_in at time zone 'UTC')::date)::integer days
   from public.attendance_sessions a where a.user_id=s.employee_id
   and a.clock_in>=p_month::timestamp at time zone 'UTC'
   and a.clock_in<(p_month+interval '1 month')::timestamp at time zone 'UTC'
 ) a on true
 left join lateral (
   select sum(least(l.monthly_installment, greatest(0,l.principal - coalesce((select sum(lr.amount) from public.loan_repayments lr join public.payroll_runs pr on pr.id=lr.run_id where lr.loan_id=l.id and pr.status='approved' and pr.pay_month<p_month),0)))) as total
   from public.employee_loans l where l.employee_id=s.employee_id and l.start_month<=p_month and l.status='active'
 ) loan on true
 left join public.salary_advances adv on adv.employee_id=s.employee_id and adv.pay_month=p_month
 left join public.employee_daily_wage dw on dw.employee_id=s.employee_id
 left join lateral (
   select p.payable_days from public.payroll_paid_day_preview(p_month) p
   where p.employee_id=s.employee_id
 ) paid on true
 cross join lateral (select case when s.prorate_attendance then
   least(1::numeric,coalesce(paid.payable_days,0)::numeric/nullif(s.expected_work_days,0))
   else 1::numeric end as ratio) factor;
 if exists(select 1 from public.employee_daily_wage dw join public.salary_structures s on s.employee_id=dw.employee_id join public.profiles p on p.id=s.employee_id and p.status='active' where not exists(select 1 from public.payroll_paid_day_preview(p_month) pd where pd.employee_id=dw.employee_id)) then raise exception 'Daily wage paid-day preview missing; generation aborted'; end if;
 return v_id;
end $function$
;
CREATE OR REPLACE FUNCTION public.payroll_approve(p_run uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not public.has_hr_role() then raise exception 'HR access required'; end if;
 if not exists(select 1 from public.payroll_runs where id=p_run and status='draft' and reviewed_at is not null) then
   raise exception 'Complete and confirm payroll review before approval';
 end if;
 update public.payroll_runs set status='approved',approved_by=auth.uid(),approved_at=now()
 where id=p_run and status='draft' and exists(select 1 from public.payroll_items where run_id=p_run);
 if not found then raise exception 'Draft payroll with employees required'; end if;
end $function$
;
COMMIT;
