-- Откат миграции 43.

CREATE OR REPLACE FUNCTION public.can_see_extra_photo(p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select (public.is_manager() and exists (select 1 from extra_photos x where x.path = p_name or x.thumb_path = p_name))
      or (public.current_employee_id() is not null
          and exists (select 1 from extra_photos x where x.owner_kind = 'request' and (x.path = p_name or x.thumb_path = p_name)))
      or (public.current_initiator_id() is not null
          and exists (select 1 from extra_photos x where x.owner_kind = 'request' and (x.path = p_name or x.thumb_path = p_name)))
$function$;

CREATE OR REPLACE FUNCTION public.can_see_request_file(p_path text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (select 1 from request_files x where x.path = p_path)
    and (public.is_manager()
      or public.current_employee_id() is not null
      or public.current_initiator_id() is not null)
$function$;
