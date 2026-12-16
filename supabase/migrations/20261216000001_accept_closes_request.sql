-- accept_request: «Принять» у МВСО теперь закрывает заявку (is_open=false, closed_at, closed_by),
-- как close_request_core. Раньше ставился только status='accepted' — заявка оставалась «открытой»,
-- плашка «Оцените заявку № …» показывалась (initiator_pending_ratings смотрит только на статус),
-- а форма оценки в карточке не появлялась (can_rate требует not is_open) — инициатор не мог оценить
-- и не мог создать новую заявку (жалоба 16.12, заявка № 219). Заодно правка данных: две залипшие
-- заявки (№ 219, № 240) закрываются. Откат: rollback/20261216000001_accept_closes_request_down.sql

create or replace function public.accept_request(p_id bigint, p_comment text default null)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  update requests set status = 'accepted', is_open = false, closed_at = now(), closed_by = public.current_employee_id()
  where id = p_id and status = 'review';
  if not found then raise exception E'\u041f\u0440\u0438\u043d\u044f\u0442\u044c \u043c\u043e\u0436\u043d\u043e \u0442\u043e\u043b\u044c\u043a\u043e \u0437\u0430\u044f\u0432\u043a\u0443 \u00ab\u041d\u0430 \u043f\u0440\u043e\u0432\u0435\u0440\u043a\u0435\u00bb'; end if;
  -- работы с ценой идут в суммы; вне прайса — после назначения цены
  update work_entries set status = 'priced' where request_id = p_id and status = 'awaiting';
  perform public.log_request_event(p_id, 'accept', 'review', 'accepted', p_comment);
end $function$;

-- разовая правка: заявки, принятые по старой логике (принята, но числилась открытой)
update requests set is_open = false, closed_at = coalesce(closed_at, now())
where status = 'accepted' and is_open = true;
