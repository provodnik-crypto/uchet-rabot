-- ============================================================
-- 20261130000001_bot_feedback.sql
-- Обратная связь через бота Телемоста:
--   1) ежеминутный забор текстовых сообщений боту (getUpdates)
--      -> таблица bot_feedback + пересылка руководителю (60133303);
--   2) ежедневная проверка голосов в опросах (getResults)
--      -> подсказка «напишите текстом» один раз человеку;
--   3) однократная рассылка 01.12.2026 09:00 UTC (14:00 Тюмени)
--      пуша и двух опросов инициаторам (руководитель/менеджер/
--      администратор/Директор магазина).
-- Только добавление: новые таблицы и функции, существенные не меняем.
-- Откат: 20261130000001_bot_feedback_down.sql
-- ============================================================

-- ---------- таблица bot_feedback (входящие тексты) ----------
create table public.bot_feedback (
  id bigint generated always as identity primary key,
  update_id bigint not null unique,
  sender_login text not null,
  sender_name text,
  message text not null,
  message_id bigint,
  received_at timestamptz not null default now(),
  relayed boolean not null default false
);
alter table public.bot_feedback enable row level security;
revoke all on public.bot_feedback from anon, authenticated;
comment on table public.bot_feedback is 'Текстовые сообщения сотрудников боту (обратная связь)';

-- ---------- таблица bot_polls (опросы и подсказки) ----------
create table public.bot_polls (
  id bigint generated always as identity primary key,
  yandex_login text not null,
  message_id bigint not null unique,
  poll_kind text not null check (poll_kind in ('score', 'topics')),
  created_at timestamptz not null default now(),
  followup_sent boolean not null default false,
  followup_at timestamptz,
  results_req bigint,
  results_req_at timestamptz
);
alter table public.bot_polls enable row level security;
revoke all on public.bot_polls from anon, authenticated;
comment on table public.bot_polls is 'Опросы обратной связи, отправленные ботом, и статус подсказки';

-- ---------- таблица bot_state (состояние задач) ----------
create table public.bot_state (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);
alter table public.bot_state enable row level security;
revoke all on public.bot_state from anon, authenticated;

-- ---------- таблица bot_mass (журнал массовой рассылки) ----------
create table public.bot_mass (
  id bigint generated always as identity primary key,
  yandex_login text not null,
  kind text not null,
  request_id bigint,
  ok boolean,
  response text,
  created_at timestamptz not null default now()
);
alter table public.bot_mass enable row level security;
revoke all on public.bot_mass from anon, authenticated;

-- ---------- bot_state_get / bot_state_set ----------
create function public.bot_state_get(p_key text) returns text
language sql security definer set search_path to 'public'
as $body$
  select value from public.bot_state where key = p_key
$body$;

create function public.bot_state_set(p_key text, p_value text) returns void
language sql security definer set search_path to 'public'
as $body$
  insert into public.bot_state (key, value) values (p_key, p_value)
  on conflict (key) do update set value = excluded.value, updated_at = now()
$body$;

revoke all on function public.bot_state_get(text) from public, anon, authenticated;
revoke all on function public.bot_state_set(text, text) from public, anon, authenticated;

-- ---------- bot_http_get_auth (GET с токеном бота) ----------
create function public.bot_http_get_auth(p_url text, p_params jsonb default '{}'::jsonb) returns bigint
language plpgsql security definer set search_path to 'public', 'net', 'vault'
as $body$
declare
  v_token text;
begin
  select decrypted_secret into v_token
  from vault.decrypted_secrets
  where name = 'messenger_bot_token';
  if v_token is null then
    raise exception 'нет токена в vault';
  end if;
  return net.http_get(
    url => p_url,
    params => p_params,
    headers => jsonb_build_object('Authorization', 'OAuth ' || v_token),
    timeout_milliseconds => 15000
  );
end
$body$;

revoke all on function public.bot_http_get_auth(text, jsonb) from public, anon, authenticated;

-- ---------- bot_create_poll (опрос в личку) ----------
create function public.bot_create_poll(p_login text, p_title text, p_answers jsonb, p_max_choices int) returns bigint
language plpgsql security definer set search_path to 'public', 'net', 'vault'
as $body$
declare
  v_token text;
  v_req bigint;
begin
  select decrypted_secret into v_token
  from vault.decrypted_secrets
  where name = 'messenger_bot_token';
  if v_token is null then
    raise exception 'нет токена в vault';
  end if;
  select net.http_post(
    url => 'https://botapi.messenger.yandex.net/bot/v1/messages/createPoll/',
    headers => jsonb_build_object('Authorization', 'OAuth ' || v_token),
    body => jsonb_build_object(
      'login', p_login || '@lemanapro.ru',
      'title', p_title,
      'answers', p_answers,
      'max_choices', p_max_choices,
      'is_anonymous', false),
    timeout_milliseconds => 15000
  ) into v_req;
  return v_req;
end
$body$;

revoke all on function public.bot_create_poll(text, text, jsonb, int) from public, anon, authenticated;

-- ---------- bot_feedback_tick (ежеминутно: пересылка текстов) ----------
create function public.bot_feedback_tick() returns void
language plpgsql security definer set search_path to 'public', 'net', 'vault'
as $body$
declare
  v_req text;
  v_req_at timestamptz;
  v_content text;
  v_upd jsonb;
  v_max bigint;
  v_off bigint;
begin
  v_req := public.bot_state_get('updates_req');
  if v_req is not null and v_req <> '' then
    v_req_at := nullif(public.bot_state_get('updates_req_at'), '')::timestamptz;
    select content into v_content from net._http_response where id = v_req::bigint;
    if found then
      begin
        for v_upd in select jsonb_array_elements((v_content::jsonb) -> 'updates') loop
          if coalesce(v_upd ->> 'text', '') <> ''
             and coalesce(v_upd -> 'from' ->> 'robot', 'false') = 'false' then
            insert into public.bot_feedback
              (update_id, sender_login, sender_name, message, message_id)
            values
              ((v_upd ->> 'update_id')::bigint,
               coalesce(v_upd -> 'from' ->> 'login', ''),
               coalesce(v_upd -> 'from' ->> 'display_name', ''),
               v_upd ->> 'text',
               nullif(v_upd ->> 'message_id', '')::bigint)
            on conflict (update_id) do nothing;
            if found then
              perform public.bot_send('60133303',
                '💬 Обратная связь от ' || coalesce(v_upd -> 'from' ->> 'display_name', '?')
                || ' (' || coalesce(v_upd -> 'from' ->> 'login', '?') || '):'
                || chr(10) || (v_upd ->> 'text'),
                false);
            end if;
          end if;
          if coalesce((v_upd ->> 'update_id')::bigint, 0) > coalesce(v_max, 0) then
            v_max := (v_upd ->> 'update_id')::bigint;
          end if;
        end loop;
        if v_max is not null then
          perform public.bot_state_set('updates_offset', (v_max + 1)::text);
        end if;
      exception when others then
        perform public.bot_state_set('tick_error', 'feedback: ' || sqlstate || ' ' || sqlerrm);
      end;
      perform public.bot_state_set('updates_req', '');
    elsif v_req_at is null or v_req_at < now() - interval '2 minutes' then
      perform public.bot_state_set('updates_req', '');
    end if;
  end if;
  if coalesce(public.bot_state_get('updates_req'), '') = '' then
    v_off := coalesce(nullif(public.bot_state_get('updates_offset'), ''), '0')::bigint;
    perform public.bot_state_set('updates_req_at', now()::text);
    perform public.bot_state_set('updates_req',
      public.bot_http_get_auth(
        'https://botapi.messenger.yandex.net/bot/v1/messages/getUpdates/',
        jsonb_build_object('limit', 100, 'offset', v_off))::text);
  end if;
end
$body$;

revoke all on function public.bot_feedback_tick() from public, anon, authenticated;

-- ---------- bot_votes_tick (ежедневно: голоса и подсказка) ----------
create function public.bot_votes_tick() returns void
language plpgsql security definer set search_path to 'public', 'net', 'vault'
as $body$
declare
  v_row record;
  v_content text;
  v_cnt int;
begin
  for v_row in
    select p.id, p.yandex_login, p.results_req, p.results_req_at
    from public.bot_polls p
    where p.results_req is not null
  loop
    select content into v_content from net._http_response where id = v_row.results_req;
    if found then
      begin
        v_cnt := nullif(v_content::jsonb ->> 'voted_count', '')::int;
        if coalesce(v_cnt, 0) > 0 then
          if not exists (
            select 1 from public.bot_polls p2
            where p2.yandex_login = v_row.yandex_login and p2.followup_sent
          ) then
            perform public.bot_send(
              split_part(v_row.yandex_login, '@', 1),
              '🙌 Спасибо за оценку!' || chr(10) || chr(10)
              || 'А теперь дополните её парой слов — просто **напишите сообщение в этот чат**: что понравилось, что не работает, чего не хватает.' || chr(10) || chr(10)
              || 'Это и есть форма обратной связи — всё дойдёт до нас.',
              false);
          end if;
          update public.bot_polls
          set followup_sent = true, followup_at = now(), results_req = null
          where yandex_login = v_row.yandex_login and not followup_sent;
        else
          update public.bot_polls
          set results_req = null, results_req_at = null
          where id = v_row.id;
        end if;
      exception when others then
        perform public.bot_state_set('tick_error', 'votes: ' || sqlstate || ' ' || sqlerrm);
        update public.bot_polls
        set results_req = null, results_req_at = null
        where id = v_row.id;
      end;
    elsif v_row.results_req_at is null or v_row.results_req_at < now() - interval '10 minutes' then
      update public.bot_polls
      set results_req = null, results_req_at = null
      where id = v_row.id;
    end if;
  end loop;
  for v_row in
    select p.id, p.yandex_login, p.message_id
    from public.bot_polls p
    where not p.followup_sent and p.results_req is null
  loop
    update public.bot_polls
    set results_req = public.bot_http_get_auth(
          'https://botapi.messenger.yandex.net/bot/v1/polls/getResults',
          jsonb_build_object('login', v_row.yandex_login, 'message_id', v_row.message_id)),
        results_req_at = now()
    where id = v_row.id;
  end loop;
end
$body$;

revoke all on function public.bot_votes_tick() from public, anon, authenticated;

-- ---------- bot_feedback_mass_launch (однократно 01.12 09:00 UTC) ----------
create function public.bot_feedback_mass_launch() returns void
language plpgsql security definer set search_path to 'public', 'net', 'vault'
as $body$
declare
  v_rec record;
  v_text text;
  v_req bigint;
  v_score jsonb := '["😍 5 — Пользуюсь с удовольствием","🙂 4 — Скорее удобно","😐 3 — Нормально, есть вопросы","🙁 2 — Неудобно","❌ 1 — Не получилось начать пользоваться"]'::jsonb;
  v_topics jsonb := '["🔔 Не приходят уведомления о статусе заявки","📝 Не хватает комментариев/переписки по заявке","📷 Проблемы с фото к заявке","🧭 Непонятно, кто взял заявку и что с ней","📋 Не хватает списка «мои заявки»","✅ Всё устраивает, ничего не надо"]'::jsonb;
begin
  if coalesce(public.bot_state_get('mass_launched'), '') <> '' then
    return;
  end if;
  perform public.bot_state_set('mass_launched', now()::text);
  v_text := '💬 **LM сервис**: как вам приложение?' || chr(10) || chr(10)
    || 'Ваша обратная связь — это **опрос ниже 👇** и **сообщение в этот чат** (просто напишите, что поправить или добавить — так же, как пишете коллегам).' || chr(10) || chr(10)
    || 'Опрос займёт 20 секунд, а сообщение — минуту. Спасибо!';
  for v_rec in
    select distinct coalesce(nullif(e.yandex_login, ''), e.ldap_code) as ya
    from public.employees e
    where e.role = 'initiator'
      and e.is_active
      and (e.position like 'руководитель%'
        or e.position like 'менеджер%'
        or e.position like 'администратор%'
        or e.position = 'Директор магазина')
      and coalesce(nullif(e.yandex_login, ''), e.ldap_code) is not null
  loop
    v_req := public.bot_send(v_rec.ya, v_text, false);
    insert into public.bot_mass (yandex_login, kind, request_id)
    values (v_rec.ya || '@lemanapro.ru', 'text', v_req);
    v_req := public.bot_create_poll(v_rec.ya, 'Оцените приложение LM сервис', v_score, 1);
    insert into public.bot_mass (yandex_login, kind, request_id)
    values (v_rec.ya || '@lemanapro.ru', 'score', v_req);
    v_req := public.bot_create_poll(v_rec.ya, 'Чего не хватает в LM сервис?', v_topics, 6);
    insert into public.bot_mass (yandex_login, kind, request_id)
    values (v_rec.ya || '@lemanapro.ru', 'topics', v_req);
  end loop;
end
$body$;

revoke all on function public.bot_feedback_mass_launch() from public, anon, authenticated;

-- ---------- bot_mass_register (однократно 01.12 09:10 UTC) ----------
create function public.bot_mass_register() returns void
language plpgsql security definer set search_path to 'public', 'net', 'vault'
as $body$
declare
  v_row record;
  v_content text;
  v_mid bigint;
  v_ok boolean;
begin
  for v_row in
    select id, yandex_login, kind, request_id
    from public.bot_mass
    where ok is null and request_id is not null
  loop
    select content into v_content from net._http_response where id = v_row.request_id;
    if found then
      v_ok := coalesce(v_content::jsonb ->> 'ok', 'false')::boolean;
      v_mid := nullif(v_content::jsonb ->> 'message_id', '')::bigint;
      update public.bot_mass
      set ok = v_ok, response = left(v_content, 500)
      where id = v_row.id;
      if v_ok and v_mid is not null and v_row.kind in ('score', 'topics') then
        insert into public.bot_polls (yandex_login, message_id, poll_kind)
        values (v_row.yandex_login, v_mid, v_row.kind)
        on conflict (message_id) do nothing;
      end if;
    end if;
  end loop;
end
$body$;

revoke all on function public.bot_mass_register() from public, anon, authenticated;

-- ---------- начальное состояние ----------
insert into public.bot_state (key, value)
values ('updates_offset', '3715403081')
on conflict (key) do update set value = excluded.value, updated_at = now();

insert into public.bot_state (key, value)
values ('updates_req', '')
on conflict (key) do update set value = excluded.value, updated_at = now();

-- ---------- задания планировщика ----------
select cron.schedule('bot-feedback-tick', '* * * * *', 'select public.bot_feedback_tick()');
select cron.schedule('bot-votes-tick', '0 9 * * *', 'select public.bot_votes_tick()');
select cron.schedule('bot-mass-launch', '0 9 1 12 *', 'select public.bot_feedback_mass_launch()');
select cron.schedule('bot-mass-register', '10 9 1 12 *', 'select public.bot_mass_register()');
