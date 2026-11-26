-- 20261124000030_files_select_policy.sql
-- Request files (request_files) were not covered by any storage SELECT policy:
-- only the initiator (owner folder) could sign URLs, so manager/master presses did nothing.
-- Mirrors can_see_extra_photo semantics: any app employee/manager/initiator can view request files.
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

DROP POLICY IF EXISTS work_files_select ON storage.objects;
CREATE POLICY work_files_select ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id = 'work-photos' AND public.can_see_request_file(name));
