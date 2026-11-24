-- Экран МВСО «Сотрудники» (24.11, решение заказчика): поиск/фильтры/порции по 50.
-- Права: только руководители (is_manager). SECURITY DEFINER как у request_initiator_info.

CREATE OR REPLACE FUNCTION public.list_employees(
  p_search text DEFAULT NULL,
  p_department integer DEFAULT NULL,
  p_role text DEFAULT NULL,
  p_no_account boolean DEFAULT NULL,
  p_offset integer DEFAULT 0
)
RETURNS TABLE (
  id bigint, display_name text, icon integer, role employee_role,
  has_account boolean, is_active boolean, login text, ldap_code text,
  department_id integer, department text, position_name text, ldap_exact boolean
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
begin
  if not public.is_manager() then
    raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = '42501';
  end if;
  return query
  select e.id, e.display_name, e.icon::integer, e.role, coalesce(e.has_account, false), e.is_active,
         e.login, e.ldap_code, e.department_id::integer, d.name, e.position,
         (p_search is not null and e.ldap_code = p_search)
  from employees e
  left join departments d on d.id = e.department_id
  where (p_role is null or e.role::text = p_role)
    and (p_department is null or e.department_id = p_department)
    and (p_no_account is null or p_no_account = (e.user_id is null))
    and (
      p_search is null
      or e.display_name ilike '%' || normalize_search(p_search) || '%'
      or (p_search ~ '^\d{4,}$' and e.ldap_code like p_search || '%')
    )
  order by e.display_name, d.name nulls last
  limit 50 offset coalesce(p_offset, 0);
end
$function$;

CREATE OR REPLACE FUNCTION public.get_employee_info(p_id bigint)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
begin
  if not public.is_manager() then
    raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
      'id', e.id, 'display_name', e.display_name, 'first_name', e.first_name,
      'last_initial', e.last_initial, 'icon', e.icon, 'role', e.role,
      'login', e.login, 'has_account', coalesce(e.has_account, false), 'is_active', e.is_active,
      'grade', e.grade, 'work_phone', e.work_phone, 'ldap_code', e.ldap_code,
      'department_id', e.department_id, 'department_name', d.name,
      'position', e.position, 'mobile', c.mobile)
    from employees e
    left join departments d on d.id = e.department_id
    left join initiator_contacts c on c.employee_id = e.id
    where e.id = p_id);
end
$function$;
