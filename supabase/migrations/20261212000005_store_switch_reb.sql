-- Миграция 59: переключение магазина также для РРЭБ (ldap 60036577, Иван Г.).
-- switch_my_store(p_store) — раньше вход был только у ldap 60133303.
-- Откат: supabase/rollback/20261212000005_store_switch_reb_down.sql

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
  if not exists (select 1 from employees e where e.id = me and e.ldap_code in (E'60133303', E'60036577')) then
    raise exception E'\u0414\u043e\u0441\u0442\u0443\u043f\u043d\u043e \u0442\u043e\u043b\u044c\u043a\u043e \u0442\u0435\u0441\u0442\u043e\u0432\u044b\u043c \u0430\u043a\u043a\u0430\u0443\u043d\u0442\u0430\u043c' using errcode = '42501';
  end if;
  if not exists (select 1 from stores s where s.id = p_store and s.is_active) then
    raise exception E'\u041c\u0430\u0433\u0430\u0437\u0438\u043d \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d';
  end if;
  update employees set store_id = p_store where id = me;
  select s.code || ' ' || s.name into v_label from stores s where s.id = p_store;
  return v_label;
end
$function$;
