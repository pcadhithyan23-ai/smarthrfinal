-- Apply manually after backup. Only service role can access delivery ledger.
create table if not exists public.salary_email_delivery (
 item_id uuid primary key references public.payroll_items(id),
 status text not null check (status in ('sending','sent','failed')),
 updated_at timestamptz not null default now(),
 provider_id text
);
alter table public.salary_email_delivery enable row level security;
revoke all on public.salary_email_delivery from anon, authenticated;
grant select, insert, update on public.salary_email_delivery to service_role;
