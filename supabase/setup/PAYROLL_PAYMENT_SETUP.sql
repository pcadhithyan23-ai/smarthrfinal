-- Run after backup. Records manual confirmation only; does not transfer money.
create table if not exists public.payroll_payment_confirmations (
 item_id uuid primary key references public.payroll_items(id),
 paid_at timestamptz not null default now(),
 confirmed_by uuid not null references auth.users(id)
);
alter table public.payroll_payment_confirmations enable row level security;
revoke all on public.payroll_payment_confirmations from anon, authenticated;
grant select on public.payroll_payment_confirmations to authenticated;
create policy payment_admin_read on public.payroll_payment_confirmations for select to authenticated using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='super_admin' and p.status='active'));
create or replace function public.confirm_payroll_payment(p_item_id uuid) returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and role='super_admin' and status='active') then raise exception 'Not authorized'; end if;
 if not exists(select 1 from public.payroll_items i join public.payroll_runs r on r.id=i.run_id where i.id=p_item_id and r.status='approved' and i.net>0) then raise exception 'Payment not eligible'; end if;
 insert into public.payroll_payment_confirmations(item_id,confirmed_by) values(p_item_id,auth.uid()) on conflict(item_id) do nothing;
end; $$;
revoke all on function public.confirm_payroll_payment(uuid) from public,anon;
grant execute on function public.confirm_payroll_payment(uuid) to authenticated;
