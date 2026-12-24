-- Phase 128: Track email delivery status for issued HR letters.
BEGIN;

ALTER TABLE public.hr_letters
  ADD COLUMN IF NOT EXISTS email_status text NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS email_sent_at timestamptz;

ALTER TABLE public.hr_letters
  DROP CONSTRAINT IF EXISTS hr_letters_email_status_check;

ALTER TABLE public.hr_letters
  ADD CONSTRAINT hr_letters_email_status_check
  CHECK (email_status IN ('pending', 'sending', 'sent', 'failed'));

COMMIT;
