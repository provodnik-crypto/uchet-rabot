-- Миграция 51: в open_requests описание заявки = description, а если оно пусто -- subject (текст задачи инициатора).
-- У инициативных заявок create_initiator_request пишет задачу в subject, description остаётся NULL,
-- поэтому мастер видел в списке только категорию («Замена») без сути. subject не дублируем, если он равен operation
-- (у ITSM-импорта subject == operation, там описание живёт в description).
-- Заодно subject включён в текст поиска. Сигнатура не менялась -> CREATE OR REPLACE без DROP.
-- Откат: supabase/rollback/20261207000018_open_requests_subject_down.sql

CREATE OR REPLACE FUNCTION public.open_requests(q text DEFAULT ''::text, p_filter text DEFAULT 'all'::text, p_limit integer DEFAULT 300)
 RETURNS TABLE(id bigint, number text, service text, operation text, description text, registered_at timestamp without time zone, requester_name text, department_name text, assignee_id bigint, assignee_name text, to_contractor boolean, mine boolean, status text, priority smallint, responsible_id bigint, responsible_name text, plan_minutes integer, spent_minutes integer, returned boolean, member boolean, unread integer, due_at timestamp without time zone, hold_reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_store smallint;
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430'; end if;
  select coalesce(e.store_id, public.default_store_id()) into v_store from employees e where e.id = me;
  return query
    select r.id, r.number, r.service, r.operation,
           coalesce(nullif(r.description, E''), nullif(r.subject, r.operation)) as description, r.registered_at,
           coalesce(public.requester_short(r.requester), cr.display_name) as requester_name,
           d.name as department_name, r.assignee_id, a.display_name, r.to_contractor,
           coalesce(r.assignee_id = me, false) or coalesce(r.responsible_id = me, false),
           r.status, r.priority, r.responsible_id, rp.display_name, r.plan_minutes,
           (select coalesce(sum(x.minutes), 0)::int from shift_requests x where x.request_id = r.id),
           r.returned_comment is not null,
           exists (select 1 from request_members m where m.request_id = r.id and m.employee_id = me),
           public.request_unread(r.id, me, false), r.due_at, r.hold_reason
    from requests r
    left join employees a on a.id = r.assignee_id
    left join employees cr on cr.id = r.created_by
    left join departments d on d.id = r.department_id
    left join employees rp on rp.id = r.responsible_id
    where r.is_open and r.status <> E'accepted'
      and (r.store_id = v_store or r.responsible_id = me)
      and (p_filter is distinct from E'mine' or r.assignee_id = me or r.responsible_id = me
           or exists (select 1 from request_members m where m.request_id = r.id and m.employee_id = me))
      and (p_filter is distinct from E'contractor' or r.status = E'contractor')
      and ((p_filter = E'paused' and r.status = E'paused') or (p_filter is distinct from E'paused' and r.status <> E'paused'))
      and public.search_words_match(public.normalize_search(
            r.number || E' ' || coalesce(r.operation, E'') || E' ' || coalesce(r.description, E'') || E' ' || coalesce(nullif(r.subject, r.operation), E'') || E' ' || coalesce(r.service, E'')), q)
    order by (coalesce(r.assignee_id = me, false) or coalesce(r.responsible_id = me, false)) desc,
             r.priority, r.registered_at desc nulls last, r.id desc
    limit least(greatest(p_limit, 1), 500);
end $function$;
