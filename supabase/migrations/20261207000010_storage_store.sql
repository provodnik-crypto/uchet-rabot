-- Миграция 43 (этап 2, перед заливкой): фото и файлы — доступ только своего магазина.
-- can_see_extra_photo / can_see_request_file (политики storage) теперь проверяют store_id заявки.
-- В приложении фото и так показывались только своего магазина; эта правка закрывает прямой
-- доступ по ссылке (storage-политики). Пользователь без магазина (офис) видит всё.
-- Откат: supabase/rollback/20261207000010_storage_store_down.sql

CREATE OR REPLACE FUNCTION public.can_see_extra_photo(p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from extra_photos x
    left join requests r on r.id = x.owner_id and x.owner_kind = 'request'
    where (x.path = p_name or x.thumb_path = p_name)
      and (r.id is null or (public.current_store_id() is null or r.store_id = public.current_store_id()))
      and (public.is_manager() or public.current_employee_id() is not null or public.current_initiator_id() is not null)
  )
$function$;

CREATE OR REPLACE FUNCTION public.can_see_request_file(p_path text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from request_files x
    join requests r on r.id = x.request_id
    where x.path = p_path and (public.current_store_id() is null or r.store_id = public.current_store_id())
      and (public.is_manager() or public.current_employee_id() is not null or public.current_initiator_id() is not null)
  )
$function$;
