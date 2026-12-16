-- откат: прежнее «Принять» (не закрывает заявку) — приёмка снова оставляет is_open=true
-- и плашка оценки будет появляться без формы оценки (смотреть 20261216000001).
-- Правка данных (закрытие № 219, № 240) не откатывается намеренно: оценка инициатором их состояние и так исправляет.
create or replace function public.accept_request(p_id bigint, p_comment text default null)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  update requests set status = 'accepted' where id = p_id and status = 'review';
  if not found then raise exception E'\u041f\u0440\u0438\u043d\u044f\u0442\u044c \u043c\u043e\u0436\u043d\u043e \u0442\u043e\u043b\u044c\u043a\u043e \u0437\u0430\u044f\u0432\u043a\u0443 \u00ab\u041d\u0430 \u043f\u0440\u043e\u0432\u0435\u0440\u043a\u0435\u00bb'; end if;
  update work_entries set status = 'priced' where request_id = p_id and status = 'awaiting';
  perform public.log_request_event(p_id, 'accept', 'review', 'accepted', p_comment);
end $function$;
