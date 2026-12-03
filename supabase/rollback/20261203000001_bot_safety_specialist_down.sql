-- ============================================================
-- 20261203000001_bot_safety_specialist_down.sql
-- Возврат к версии без специалиста по охране труда
-- (функция без строки «⚠️ Заявка связана с безопасностью»).
-- ============================================================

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
    (case when new.priority = 1 then E'\nСрочно' else '' end);
  perform public.bot_notify_managers(v_msg, new.priority = 1);
  return new;
end
$body$;

create trigger bot_initiator_request
after insert on public.requests
for each row execute function public.bot_on_initiator_request();

delete from public.bot_state where key = 'safety_specialist_login';
