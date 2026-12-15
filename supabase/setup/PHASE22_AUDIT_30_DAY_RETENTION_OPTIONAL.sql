-- PHASE 22: OPTIONAL DESTRUCTIVE AUDIT RETENTION.
-- IMPORTANT: Permanently deletes audit history older than 30 days.
-- Back up audit_events before running. Check regulatory retention requirements.
-- This is intentionally NOT automatically applied by the Flutter app.
-- Supabase pg_cron extension must be available/enabled.
create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule(
  'smarthr-audit-30-day-retention',
  '15 2 * * *',
  $$delete from public.audit_events where created_at < now() - interval '30 days'$$
);
-- To cancel: select cron.unschedule('smarthr-audit-30-day-retention');
