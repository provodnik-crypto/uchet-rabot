-- 20261124000030_files_select_policy_down.sql
-- Restore: request files visible only to their owner (initiator folder policy).
DROP POLICY IF EXISTS work_files_select ON storage.objects;
DROP FUNCTION IF EXISTS public.can_see_request_file(text);
