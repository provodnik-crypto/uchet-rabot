-- Откат миграции 40: убрать переключение магазина и вернуть whoami без магазина.
DROP FUNCTION IF EXISTS public.switch_my_store(smallint);

DROP FUNCTION IF EXISTS public.whoami();
CREATE OR REPLACE FUNCTION public.whoami()
 RETURNS TABLE(id bigint, display_name text, role employee_role, login text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select e.id, e.display_name, e.role, e.login
  from public.employees e
  where e.user_id = auth.uid() and e.is_active and e.role in ('master', 'manager', 'initiator')
$function$;
