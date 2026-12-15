begin;
drop policy if exists hd_ticket_read on public.helpdesk_tickets;
create policy hd_ticket_read on public.helpdesk_tickets for select to authenticated using(public.hr_letters_active() and (employee_id=auth.uid() or public.hr_letters_admin()));
commit;
