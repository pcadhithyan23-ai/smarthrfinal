-- Phase 21: payroll for a calendar month may be generated only from
-- the first day of the FOLLOWING month (Asia/Kolkata business date).
-- Run in the SmartHr Supabase SQL editor before using the updated app.
-- This migration does not alter or delete existing payroll records.

create or replace function public.payroll_month_unlock_status(p_month date)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select jsonb_build_object(
    'unlock_date', (date_trunc('month', p_month::timestamp) + interval '1 month')::date,
    'can_generate', (timezone('Asia/Kolkata', now())::date >=
      (date_trunc('month', p_month::timestamp) + interval '1 month')::date),
    'today', timezone('Asia/Kolkata', now())::date
  );
$$;

grant execute on function public.payroll_month_unlock_status(date) to authenticated;

create or replace function public.enforce_payroll_month_unlock()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
declare
  unlock_day date;
begin
  if new.pay_month is null then
    raise exception 'Payroll month is required.';
  end if;
  unlock_day := (date_trunc('month', new.pay_month::timestamp) + interval '1 month')::date;
  if timezone('Asia/Kolkata', now())::date < unlock_day then
    raise exception 'Payroll for % will be available from %.',
      to_char(new.pay_month, 'YYYY-MM'), unlock_day
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_enforce_payroll_month_unlock on public.payroll_runs;
create trigger trg_enforce_payroll_month_unlock
before insert or update of pay_month on public.payroll_runs
for each row execute function public.enforce_payroll_month_unlock();

-- Existing payroll rows remain unchanged. The trigger prevents new early runs,
-- including direct calls to the existing payroll_generate RPC.
