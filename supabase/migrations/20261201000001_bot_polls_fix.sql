-- ============================================================
-- 20261201000001_bot_polls_fix.sql
-- message_id опроса в Телемосте уникален только в рамках чата,
-- поэтому уникальность реестра опросов — пара (yandex_login, message_id).
-- Заодно досегистрируем опросы, не попавшие в реестр из-за старого
-- ограничения (ответы уже есть в bot_mass).
-- ============================================================

alter table public.bot_polls drop constraint bot_polls_message_id_key;

alter table public.bot_polls add constraint bot_polls_login_message_key unique (yandex_login, message_id);

insert into public.bot_polls (yandex_login, message_id, poll_kind)
select bm.yandex_login, (bm.response::jsonb ->> 'message_id')::bigint, bm.kind
from public.bot_mass bm
where bm.kind in ('score', 'topics')
  and bm.ok = true
  and bm.response::jsonb ->> 'message_id' is not null
on conflict do nothing;
