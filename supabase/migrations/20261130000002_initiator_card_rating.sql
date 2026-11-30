-- Миграция 32: initiator_request_card отдаёт can_rate / rating_score / rating_comment.
-- Баг: у инициатора не показывался блок оценки выполненной заявки (клиент ждёт r.can_rate,
-- а функция этот ключ не возвращала) — инициатор не мог оценить заявку и был заблокирован шлюзом.
-- Откат: см. supabase/rollback/20261130000002_initiator_card_rating_down.sql

CREATE OR REPLACE FUNCTION public.initiator_request_card(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_initiator_id();
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = E'42501'; end if;
  return (
    select jsonb_build_object(
      E'id', r.id, E'number', r.number, E'subject', r.subject, E'operation', r.operation,
      E'status', case when r.is_open then r.status when r.status = E'cancelled' then E'cancelled' else E'closed' end,
      E'priority', r.priority, E'place', r.place, E'materials', r.materials,
      E'urgent_reason', r.urgent_reason, E'due_at', r.due_at, E'registered_at', r.registered_at,
      E'creator_name', cr.display_name, E'master_name', m.display_name, E'department_name', d.name,
      E'is_mine', r.created_by = me,
      E'can_rate', (not r.is_open and r.status = E'accepted' and r.created_by = me
                    and not exists (select 1 from request_ratings rt where rt.request_id = r.id)),
      E'rating_score', rt.score,
      E'rating_comment', rt.comment,
      E'close_comment', (select e.comment from request_events e
                        where e.request_id = r.id and e.kind in (E'cancel', E'close') order by e.id desc limit 1),
      E'can_cancel', r.is_open and r.status = E'waiting' and r.created_by = me,
      E'files', coalesce((select jsonb_agg(jsonb_build_object(E'path', x.path, E'name', x.name, E'size_bytes', x.size_bytes) order by x.position)
                          from request_files x where x.request_id = r.id), E'[]'::jsonb),
      E'photos', coalesce((select jsonb_agg(jsonb_build_object(E'path', x.path, E'thumb_path', x.thumb_path) order by x.position)
                          from extra_photos x where x.owner_kind = E'request' and x.owner_id = r.id), E'[]'::jsonb))
    from requests r
    left join employees cr on cr.id = r.created_by
    left join employees m on m.id = r.assignee_id
    left join departments d on d.id = r.department_id
    left join request_ratings rt on rt.request_id = r.id
    where r.id = p_id
      and (r.created_by = me
           or exists (select 1 from employees e where e.id = me and e.department_id is not null
                      and r.department_id = e.department_id)));
end $function$
