-- Миграция 40: быстрое переключение магазина для тестового логина 60133303 (РЭБ, Роман Я.).
-- switch_my_store(p_store) — меняет store_id сотрудника (вход только у ldap 60133303);
-- whoami — добавлены store_id и store_name (клиент показывает текущий магазин).
-- Откат: supabase/rollback/20261207000007_store_switch_down.sql

DROP FUNCTION IF EXISTS public.whoami();
CREATE OR REPLACE FUNCTION public.whoami()
 RETURNS TABLE(id bigint, display_name text, role employee_role, login text, store_id smallint, store_name text, ldap_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select e.id, e.display_name, e.role, e.login, e.store_id,
         (select s.code || ' ' || s.name from stores s where s.id = e.store_id),
         e.ldap_code
  from public.employees e
  where e.user_id = auth.uid() and e.is_active and e.role in ('master', 'manager', 'initiator')
$function$;

CREATE OR REPLACE FUNCTION public.switch_my_store(p_store smallint)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_label text;
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = '42501'; end if;
  if not exists (select 1 from employees e where e.id = me and e.ldap_code = E'60133303') then
    raise exception E'\u0414\u043e\u0441\u0442\u0443\u043f\u043d\u043e \u0442\u043e\u043b\u044c\u043a\u043e \u0442\u0435\u0441\u0442\u043e\u0432\u043e\u043c\u0443 \u0430\u043a\u043a\u0430\u0443\u043d\u0442\u0443' using errcode = '42501';
  end if;
  if not exists (select 1 from stores s where s.id = p_store and s.is_active) then
    raise exception E'\u041c\u0430\u0433\u0430\u0437\u0438\u043d \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d';
  end if;
  update employees set store_id = p_store where id = me;
  select s.code || ' ' || s.name into v_label from stores s where s.id = p_store;
  return v_label;
end
$function$;
