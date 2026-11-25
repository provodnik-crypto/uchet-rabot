DROP TRIGGER IF EXISTS bot_request_event ON public.request_events;
DROP FUNCTION IF EXISTS public.bot_on_request_event();
CREATE OR REPLACE FUNCTION public.bot_yandex_login(p_employee bigint)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare v text;
begin
  if p_employee is null then return null; end if;
  select coalesce(nullif(yandex_login, E''),
                  case when login ~ E'^[0-9]{3,20}$' then login end)
    into v
  from employees
  where id = p_employee and is_active;
  return v;
end $function$;

