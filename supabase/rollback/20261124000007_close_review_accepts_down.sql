-- 20261124000007 down: возвращает close_request_core без ветки «На проверке»
-- (до миграции 20261124000007). Данные (accepted у закрытых review) не трогаем:
-- обратная переводка принятых заявок в review была бы опасной.

CREATE OR REPLACE FUNCTION public.close_request_core(p_id bigint)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare r requests;
begin
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430\u0020\u043D\u0435\u0020\u043D\u0430\u0439\u0434\u0435\u043D\u0430'; end if;
  if r.status in ('in_work', 'paused') then
    update requests set status = 'waiting', responsible_id = null, taken_at = null, returned_comment = null,
                        hold_reason = null, hold_for = null, paused_at = null, pause_request = null, pause_requested_at = null
    where id = p_id;
    delete from request_members where request_id = p_id;
    perform public.log_request_event(p_id, 'assign', r.status, 'waiting',
      E'\u0417\u0430\u044F\u0432\u043A\u0430\u0020\u0437\u0430\u043A\u0440\u044B\u0442\u0430\u0020\u2014\u0020\u0441\u043D\u044F\u0442\u0430\u0020\u0441\u0020\u043C\u0430\u0441\u0442\u0440\u0430\u0020' || coalesce((select display_name from employees where id = r.responsible_id), ''));
  end if;
  update requests set is_open = false, closed_at = now(), closed_by = public.current_employee_id() where id = p_id;
  if r.status = 'in_work' then perform public.resume_next(r.responsible_id); end if;
end $function$;
