-- SmartHr Version 0.2 | Phase 105: Announcements & Events
-- Run once in Supabase SQL Editor. Does not modify existing notification records.

create table if not exists public.company_announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(trim(title)) between 1 and 120),
  message text not null check (char_length(trim(message)) between 1 and 1000),
  item_type text not null default 'announcement' check (item_type in ('announcement','event')),
  event_date date,
  event_time time,
  venue text,
  target_type text not null default 'all' check (target_type in ('all','branch','department')),
  branch_id uuid references public.branches(id) on delete set null,
  department_id uuid references public.departments(id) on delete set null,
  is_published boolean not null default true,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint announcement_target_value check (
    (target_type='all' and branch_id is null and department_id is null) or
    (target_type='branch' and branch_id is not null and department_id is null) or
    (target_type='department' and department_id is not null and branch_id is null)
  ),
  constraint announcement_event_date check (item_type <> 'event' or event_date is not null)
);

create index if not exists company_announcements_created_idx on public.company_announcements(created_at desc);
create index if not exists company_announcements_branch_idx on public.company_announcements(branch_id) where branch_id is not null;
create index if not exists company_announcements_department_idx on public.company_announcements(department_id) where department_id is not null;

create or replace function public.smarthr_can_view_announcement(p_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.company_announcements a
    where a.id=p_id and a.is_published=true and exists (
      select 1 from public.profiles p
      where p.id=(select auth.uid()) and p.status='active'
    ) and (
      a.target_type='all' or
      (a.target_type='branch' and exists(select 1 from public.employee_records er where er.user_id=(select auth.uid()) and er.branch_id=a.branch_id)) or
      (a.target_type='department' and exists(select 1 from public.employee_records er where er.user_id=(select auth.uid()) and er.department_id=a.department_id))
    )
  );
$$;

alter table public.company_announcements enable row level security;
drop policy if exists company_announcements_read_target on public.company_announcements;
create policy company_announcements_read_target on public.company_announcements for select to authenticated
using (public.has_hr_role() or public.smarthr_can_view_announcement(id));
drop policy if exists company_announcements_insert_hr on public.company_announcements;
create policy company_announcements_insert_hr on public.company_announcements for insert to authenticated
with check (public.has_hr_role() and created_by=(select auth.uid()));
drop policy if exists company_announcements_update_hr on public.company_announcements;
create policy company_announcements_update_hr on public.company_announcements for update to authenticated
using (public.has_hr_role()) with check (public.has_hr_role());
drop policy if exists company_announcements_delete_hr on public.company_announcements;
create policy company_announcements_delete_hr on public.company_announcements for delete to authenticated
using (public.has_hr_role());

create or replace function public.smarthr_announcement_notify_trigger()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_recipient record;
  v_kind text;
begin
  if new.is_published and (tg_op='INSERT' or (old.is_published is distinct from new.is_published)) then
    v_kind := case when new.item_type='event' then 'company_event' else 'announcement' end;
    for v_recipient in
      select p.id from public.profiles p
      left join public.employee_records er on er.user_id=p.id
      where p.status='active'
        and (new.target_type='all'
          or (new.target_type='branch' and er.branch_id=new.branch_id)
          or (new.target_type='department' and er.department_id=new.department_id))
    loop
      insert into public.smarthr_notifications(recipient_id,event_type,title,body,source_id)
      values(v_recipient.id,v_kind,new.title,
        case when new.item_type='event' then
          left(new.message || case when new.event_date is not null then ' | Date: '||new.event_date::text else '' end || case when new.event_time is not null then ' | Time: '||new.event_time::text else '' end || case when coalesce(new.venue,'')<>'' then ' | Venue: '||new.venue else '' end,1000)
        else new.message end,
        new.id)
      on conflict (recipient_id,event_type,source_id) where source_id is not null do nothing;
    end loop;
  end if;
  return new;
end;
$$;

drop trigger if exists smarthr_announcement_notify on public.company_announcements;
create trigger smarthr_announcement_notify after insert or update of is_published on public.company_announcements
for each row execute function public.smarthr_announcement_notify_trigger();

revoke all on function public.smarthr_can_view_announcement(uuid) from public;
grant execute on function public.smarthr_can_view_announcement(uuid) to authenticated;
