-- ============================================================
-- 20261203000001_bot_safety_specialist.sql
-- Заявки с кнопкой «Безопасность» (requests.safety = true):
--   1) к пушу добавляется строка «⚠️ Заявка связана с безопасностью»
--      (получают и МВСО, и специалист по охране труда);
--   2) пуш дополнительно уходит специалисту по охране труда —
--      логин хранится в bot_state (ключ safety_specialist_login),
--      меняется без правки кода.
-- ============================================================

-- ---------- логин специалиста ----------
insert into public.bot_state (key, value)
values ('safety_specialist_login', '60212992')
on conflict (key) do update set value = excluded.value, updated_at = now();

-- ---------- пересоздание триггерной функции ----------
drop trigger bot_initiator_request on public.requests;

drop function public.bot_on_initiator_request();

create function public.bot_on_initiator_request() returns trigger
language plpgsql security definer set search_path to 'public'
as $body$
declare
  v_from text;
  v_req text;
  v_reg text;
  v_mob text;
  v_msg text;
begin
  if new.source is distinct from 'initiator' then return new; end if;
  select e.display_name || ' (' || e.ldap_code || ')' into v_from
  from employees e where e.id = new.created_by;
  select nullif(trim(new.contact_phone), ''), nullif(trim(e.work_phone), ''), nullif(trim(ic.mobile), '')
    into v_req, v_reg, v_mob
  from employees e
  left join initiator_contacts ic on ic.employee_id = e.id
  where e.id = new.created_by;
  v_msg := E'LM сервис: новая заявка № ' || coalesce(new.number, new.id::text) || E'\n'
    || coalesce(nullif(trim(new.subject), ''), coalesce(new.operation, '')) ||
    (case when coalesce(new.operation, '') <> '' then E'\nКатегория: ' || new.operation else '' end) ||
    (case when coalesce(new.place, '') <> '' then E'\nМесто: ' || new.place else '' end) ||
    (case when v_req is not null then E'\nТелефон: ' || v_req else '' end) ||
    (case when v_reg is not null and v_reg is distinct from v_req then E'\nРабочий телефон: ' || v_reg else '' end) ||
    (case when v_mob is not null and v_mob is distinct from v_req and v_mob is distinct from v_reg then E'\nМобильный: ' || v_mob else '' end) ||
    (case when coalesce(v_from, '') <> '' then E'\nОт: ' || v_from else '' end) ||
    (case when new.priority = 1 then E'\nСрочно' else '' end) ||
    (case when new.safety is true then E'\n⚠️ Заявка связана с безопасностью' else '' end);
  perform public.bot_notify_managers(v_msg, new.priority = 1);
  if new.safety is true then
    perform public.bot_send(coalesce(public.bot_state_get('safety_specialist_login'), ''), v_msg, true);
  end if;
  return new;
end
$body$;

create trigger bot_initiator_request
after insert on public.requests
for each row execute function public.bot_on_initiator_request();

-- ---------- права ----------
revoke all on function public.bot_on_initiator_request() from public, anon, authenticated;
