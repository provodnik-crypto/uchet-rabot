-- Откат 20261124000010_bot_two_phones.sql: вернуть прежние версии функций
-- (один телефон: coalesce(contact_phone, work_phone), без «Мобильный» из initiator_contacts).
-- Версии соответствуют состоянию прода до этой миграции (кириллица эскейпами — транспорт /pg/query).

CREATE OR REPLACE FUNCTION public.bot_on_assign()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_login text;
  v_phone text;
  v_msg text;
begin
  if new.responsible_id is null then return new; end if;
  select public.bot_yandex_login(new.responsible_id) into v_login;
  if coalesce(v_login, '') = '' then return new; end if;
  select coalesce(nullif(trim(new.contact_phone), ''), e.work_phone)
    into v_phone
  from employees e where e.id = new.created_by;
  v_msg := E'LM \u0441\u0435\u0440\u0432\u0438\u0441: \u0437\u0430\u044f\u0432\u043a\u0430 \u2116 ' || coalesce(new.number, new.id::text) || E' \u043d\u0430\u0437\u043d\u0430\u0447\u0435\u043d\u0430 \u0432\u0430\u043c' || E'\n'
    || coalesce(nullif(trim(new.subject), ''), coalesce(new.operation, '')) ||
    (case when coalesce(new.place, '') <> '' then E'\n\u041c\u0435\u0441\u0442\u043e: ' || new.place else '' end) ||
    (case when coalesce(v_phone, '') <> '' then E'\n\u0422\u0435\u043b\u0435\u0444\u043e\u043d: ' || v_phone else '' end) ||
    (case when new.priority = 1 then E'\n\u0421\u0440\u043e\u0447\u043d\u043e' else '' end);
  perform public.bot_send(v_login, v_msg, new.priority = 1);
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.bot_on_initiator_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_from text;
  v_phone text;
  v_msg text;
begin
  if new.source is distinct from 'initiator' then return new; end if;
  select e.display_name || ' (' || e.ldap_code || ')' into v_from
  from employees e where e.id = new.created_by;
  select coalesce(nullif(trim(new.contact_phone), ''), e.work_phone)
    into v_phone
  from employees e where e.id = new.created_by;
  v_msg := E'LM \u0441\u0435\u0440\u0432\u0438\u0441: \u043d\u043e\u0432\u0430\u044f \u0437\u0430\u044f\u0432\u043a\u0430 \u2116 ' || coalesce(new.number, new.id::text) || E'\n'
    || coalesce(nullif(trim(new.subject), ''), coalesce(new.operation, '')) ||
    (case when coalesce(new.operation, '') <> '' then E'\n\u041a\u0430\u0442\u0435\u0433\u043e\u0440\u0438\u044f: ' || new.operation else '' end) ||
    (case when coalesce(new.place, '') <> '' then E'\n\u041c\u0435\u0441\u0442\u043e: ' || new.place else '' end) ||
    (case when coalesce(v_phone, '') <> '' then E'\n\u0422\u0435\u043b\u0435\u0444\u043e\u043d: ' || v_phone else '' end) ||
    (case when coalesce(v_from, '') <> '' then E'\n\u041e\u0442: ' || v_from else '' end) ||
    (case when new.priority = 1 then E'\n\u0421\u0440\u043e\u0447\u043d\u043e' else '' end);
  perform public.bot_notify_managers(v_msg, new.priority = 1);
  return new;
end $function$;
