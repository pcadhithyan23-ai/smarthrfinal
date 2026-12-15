-- SmartHr v0.8 - Phase 116: push notifications to phones / browsers.
-- NOT EXECUTED by the author; run on staging first. Requires smarthr_notifications.
-- Flow: a row is added to smarthr_notifications -> trigger -> Edge Function send-push
--       -> Firebase Cloud Messaging -> the employee's phone / browser.

BEGIN;

CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

CREATE TABLE IF NOT EXISTS public.push_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  token text NOT NULL UNIQUE,
  platform text NOT NULL DEFAULT 'web',
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS push_tokens_user_idx ON public.push_tokens(user_id);
ALTER TABLE public.push_tokens ENABLE ROW LEVEL SECURITY;   -- no policies: only the functions below use it

-- One row holding the shared secret and the Edge Function address (never readable by app users).
CREATE TABLE IF NOT EXISTS public.push_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  secret text NOT NULL,
  function_url text NOT NULL
);
ALTER TABLE public.push_settings ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.register_push_token(p_token text, p_platform text DEFAULT 'web')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Login required'; END IF;
  IF p_token IS NULL OR length(p_token) < 20 OR length(p_token) > 4096 THEN RAISE EXCEPTION 'Invalid token'; END IF;
  INSERT INTO public.push_tokens(user_id, token, platform)
  VALUES (auth.uid(), p_token, left(coalesce(p_platform, 'web'), 20))
  ON CONFLICT (token) DO UPDATE SET user_id = auth.uid(), platform = excluded.platform, updated_at = now();
END $$;
REVOKE ALL ON FUNCTION public.register_push_token(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_push_token(text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.smarthr_push_on_notification()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_cfg record;
BEGIN
  SELECT secret, function_url INTO v_cfg FROM public.push_settings LIMIT 1;
  IF NOT FOUND THEN RETURN NEW; END IF;
  BEGIN
    PERFORM net.http_post(
      url := v_cfg.function_url,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_cfg.secret),
      body := jsonb_build_object('recipient_id', NEW.recipient_id, 'title', NEW.title, 'body', NEW.body,
                                 'event_type', NEW.event_type, 'id', NEW.id));
  EXCEPTION WHEN OTHERS THEN
    NULL;  -- a push problem must never stop the notification from being saved
  END;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_smarthr_push_on_notification ON public.smarthr_notifications;
CREATE TRIGGER trg_smarthr_push_on_notification
AFTER INSERT ON public.smarthr_notifications
FOR EACH ROW EXECUTE FUNCTION public.smarthr_push_on_notification();

COMMIT;

-- AFTER deploying the Edge Function and adding its secrets, run ONCE (use your own random text):
-- insert into public.push_settings(secret, function_url)
-- values ('PUT-A-LONG-RANDOM-TEXT-HERE', 'https://bzecekivnmdqdajrgvdk.supabase.co/functions/v1/send-push');
