begin;
create table if not exists public.payroll_extra_payments(id uuid primary key default gen_random_uuid(), employee_id uuid not null references public.profiles(id), kind text not null check(kind in ('Bonus','Incentive','Arrears')), amount numeric(14,2) not null check(amount>0), period date not null, reason text not null, mode text not null check(mode in ('Separate','With salary')), status text not null default 'Pending' check(status in ('Pending','Approved','Paid','Cancelled')), item_id uuid references public.payroll_items(id), paid_at timestamptz, payment_reference text, created_at timestamptz default now(), email_status text not null default 'pending');
alter table public.payroll_extra_payments enable row level security;
revoke all on public.payroll_extra_payments from anon,authenticated;
grant select on public.payroll_extra_payments to authenticated;
drop policy if exists extra_read on public.payroll_extra_payments;
create policy extra_read on public.payroll_extra_payments for select to authenticated using(public.hr_letters_admin() or (public.hr_letters_active() and employee_id=auth.uid() and status='Paid'));
create or replace function public.extra_create(p_employee uuid,p_kind text,p_amount numeric,p_period date,p_reason text,p_mode text) returns uuid language plpgsql security definer set search_path=public,pg_temp as $$ declare v uuid; begin
if not public.hr_letters_admin() then raise exception 'Not authorized'; end if;
if not exists(select 1 from profiles where id=p_employee and status='active') then raise exception 'Employee unavailable'; end if;
insert into payroll_extra_payments(employee_id,kind,amount,period,reason,mode) values(p_employee,p_kind,p_amount,date_trunc('month',p_period)::date,p_reason,p_mode) returning id into v; return v; end; $$;
create or replace function public.extra_action(p_id uuid,p_action text,p_reference text default null) returns void language plpgsql security definer set search_path=public,pg_temp as $$ declare e payroll_extra_payments%rowtype; i payroll_items%rowtype; begin
if not public.hr_letters_admin() then raise exception 'Not authorized'; end if;
select * into strict e from payroll_extra_payments where id=p_id for update;
if p_action='approve' and e.status='Pending' then update payroll_extra_payments set status='Approved' where id=p_id;
elsif p_action='link' and e.status='Approved' and e.mode='With salary' and e.item_id is null then
select pi.* into strict i from payroll_items pi join payroll_runs r on r.id=pi.run_id where pi.employee_id=e.employee_id and r.pay_month=e.period and r.status='draft' for update of pi;
perform public.payroll_adjust(i.id,coalesce(i.bonus,0)+e.amount,coalesce(i.overtime_pay,0),coalesce(i.deductions,0));
update payroll_extra_payments set item_id=i.id where id=p_id;
elsif p_action='pay' and e.status='Approved' and e.mode='Separate' and length(trim(coalesce(p_reference,'')))>0 then
update payroll_extra_payments set status='Paid',paid_at=now(),payment_reference=p_reference where id=p_id;
insert into smarthr_notifications(recipient_id,title,body,event_type) values(e.employee_id,e.kind||' payment','Your payment has been confirmed. Open My Payslips.','payroll_extra');
else raise exception 'Action not available'; end if; end; $$;
create or replace function public.extra_salary_paid() returns trigger language plpgsql security definer set search_path=public,pg_temp as $$ begin
update payroll_extra_payments set status='Paid',paid_at=new.paid_at,payment_reference='Monthly salary' where item_id=new.item_id and status='Approved'; return new; end; $$;
drop trigger if exists extra_salary_paid on public.payroll_payment_confirmations;
create trigger extra_salary_paid after insert on public.payroll_payment_confirmations for each row execute function public.extra_salary_paid();
revoke all on function public.extra_create(uuid,text,numeric,date,text,text),public.extra_action(uuid,text,text) from public,anon;
grant execute on function public.extra_create(uuid,text,numeric,date,text,text),public.extra_action(uuid,text,text) to authenticated;
commit;
