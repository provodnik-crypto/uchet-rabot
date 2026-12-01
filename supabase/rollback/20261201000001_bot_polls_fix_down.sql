-- ============================================================
-- 20261201000001_bot_polls_fix_down.sql
-- ============================================================

-- удалить строки, добавленные досегистрацией (не входили в старый реестр)
delete from public.bot_polls bp
where not exists (
  select 1
  from public.bot_mass bm
  where bm.kind in ('score', 'topics')
    and bm.ok = true
    and bm.yandex_login = bp.yandex_login
    and (bm.response::jsonb ->> 'message_id')::bigint = bp.message_id
    and (bp.yandex_login, bp.message_id) in (
      select bm2.yandex_login, (bm2.response::jsonb ->> 'message_id')::bigint
      from public.bot_mass bm2
    )
);

alter table public.bot_polls drop constraint bot_polls_login_message_key;

alter table public.bot_polls add constraint bot_polls_message_id_key unique (message_id);
