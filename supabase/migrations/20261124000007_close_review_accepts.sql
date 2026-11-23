-- 20261124000007: close_request_core: закрытие заявки из «На проверке» = принять работы и закрыть.
-- Жалоба МВСО 23.11 (заявка № 113): закрытие из review оставляло статус «На проверке» и работы
-- в awaiting — заявка продолжала требовать приёмки. Теперь закрытие из review ставит status='accepted'
-- и переводит работы awaiting -> priced (как accept_request). Событие 'close' с причиной логирует
-- set_request_open (вызывающая функция) — там не менялось.
-- Разовая правка данных: заявки, закрытые в состоянии review, становятся accepted; их awaiting-работы — priced.
-- Откат: supabase/rollback/20261124000007_close_review_accepts_down.sql (возвращает прежнюю функцию).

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
  if r.status = 'review' then
    update requests set status = 'accepted' where id = p_id;
    update work_entries set status = 'priced' where request_id = p_id and status = 'awaiting';
  end if;
  update requests set is_open = false, closed_at = now(), closed_by = public.current_employee_id() where id = p_id;
  if r.status = 'in_work' then perform public.resume_next(r.responsible_id); end if;
end $function$;

UPDATE requests SET status = 'accepted' WHERE is_open = false AND status = 'review';

UPDATE work_entries w SET status = 'priced'
WHERE w.status = 'awaiting'
  AND EXISTS (SELECT 1 FROM requests r WHERE r.id = w.request_id AND r.is_open = false AND r.status = 'accepted');
