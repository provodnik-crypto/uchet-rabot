-- ============================================================
-- 20261130000001_bot_feedback_down.sql
-- Откат миграции обратной связи через бота.
-- ============================================================

-- ---------- снять задания планировщика ----------
select cron.unschedule(jobid) from cron.job where jobname in (
  'bot-feedback-tick',
  'bot-votes-tick',
  'bot-mass-launch',
  'bot-mass-register'
);

-- ---------- удалить функции ----------
drop function if exists public.bot_mass_register();
drop function if exists public.bot_feedback_mass_launch();
drop function if exists public.bot_votes_tick();
drop function if exists public.bot_feedback_tick();
drop function if exists public.bot_create_poll(text, text, jsonb, int);
drop function if exists public.bot_http_get_auth(text, jsonb);
drop function if exists public.bot_state_set(text, text);
drop function if exists public.bot_state_get(text);

-- ---------- удалить таблицы ----------
drop table if exists public.bot_mass;
drop table if exists public.bot_state;
drop table if exists public.bot_polls;
drop table if exists public.bot_feedback;
