-- SmartHr Version 0.8.2 | Phase 126: Announcement Expiry Days & Celebration App Decorations
-- Safe & idempotent: run once in Supabase SQL Editor.

-- 1. Add expiry support to company_announcements
alter table public.company_announcements
  add column if not exists display_days integer not null default 7,
  add column if not exists expires_at timestamptz;

alter table public.company_announcements
  drop constraint if exists company_announcements_display_days_check;
alter table public.company_announcements
  add constraint company_announcements_display_days_check
  check (display_days between 1 and 365);

-- Backfill expires_at for existing rows so legacy rows also follow display_days cleanly
update public.company_announcements
set expires_at = created_at + make_interval(days => greatest(1, coalesce(display_days, 7)))
where expires_at is null;

create or replace function public.smarthr_announcement_set_expiry()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.display_days is null or new.display_days < 1 or new.display_days > 365 then
    raise exception 'Display days must be between 1 and 365';
  end if;
  if tg_op = 'INSERT' then
    new.expires_at := coalesce(new.expires_at, coalesce(new.created_at, now()) + make_interval(days => new.display_days));
  elsif new.display_days is distinct from old.display_days and new.expires_at is not distinct from old.expires_at then
    new.expires_at := now() + make_interval(days => new.display_days);
  end if;
  return new;
end;
$$;

drop trigger if exists smarthr_announcement_expiry_tg on public.company_announcements;
create trigger smarthr_announcement_expiry_tg
before insert or update on public.company_announcements
for each row execute function public.smarthr_announcement_set_expiry();

create index if not exists company_announcements_expires_idx
  on public.company_announcements(expires_at desc);

-- Enforce expiry in smarthr_can_view_announcement so employees never see expired notices
create or replace function public.smarthr_can_view_announcement(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.company_announcements a
    where a.id = p_id
      and a.is_published = true
      and (a.expires_at is null or a.expires_at > now())
      and exists (
        select 1 from public.profiles p
        where p.id = (select auth.uid()) and p.status = 'active'
      )
      and (
        a.target_type = 'all' or
        (a.target_type = 'branch' and exists(
          select 1 from public.employee_records er
          where er.user_id = (select auth.uid()) and er.branch_id = a.branch_id
        )) or
        (a.target_type = 'department' and exists(
          select 1 from public.employee_records er
          where er.user_id = (select auth.uid()) and er.department_id = a.department_id
        ))
      )
  );
$$;

-- 2. Festival & celebration app-wide decorations configuration (singleton row id = 1)
create table if not exists public.app_celebration_settings (
  id integer primary key default 1 check (id = 1),
  theme_key text not null default 'none'
    check (theme_key in ('none', 'new_year', 'diwali', 'christmas', 'onam', 'confetti')),
  greeting_text text,
  duration_seconds integer not null default 8
    check (duration_seconds between 3 and 120),
  display_mode text not null default 'once'
    check (display_mode in ('once', 'every_open', 'always')),
  expires_at timestamptz,
  activation_id uuid not null default gen_random_uuid(),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

insert into public.app_celebration_settings (id, theme_key, duration_seconds, display_mode)
values (1, 'none', 8, 'once')
on conflict (id) do nothing;

alter table public.app_celebration_settings enable row level security;

drop policy if exists app_celebration_read_active on public.app_celebration_settings;
create policy app_celebration_read_active
on public.app_celebration_settings
for select
to authenticated
using (public.is_active_member());

drop policy if exists app_celebration_insert_hr on public.app_celebration_settings;
create policy app_celebration_insert_hr
on public.app_celebration_settings
for insert
to authenticated
with check (id = 1 and public.has_module_access('Announcements & Events'));

drop policy if exists app_celebration_update_hr on public.app_celebration_settings;
create policy app_celebration_update_hr
on public.app_celebration_settings
for update
to authenticated
using (public.has_module_access('Announcements & Events'))
with check (id = 1 and public.has_module_access('Announcements & Events'));
