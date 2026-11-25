-- up: urgent (safety) and high priority first in request lists
CREATE OR REPLACE FUNCTION public.list_requests(q text DEFAULT E''::text, p_limit integer DEFAULT 100, p_status text DEFAULT E'all'::text, p_lifecycle text DEFAULT NULL::text, p_priority smallint DEFAULT NULL::smallint, p_employee bigint DEFAULT NULL::bigint)
 RETURNS TABLE(id bigint, number text, subject text, entries bigint, last_work_date date, plan_minutes integer, spent_minutes integer, state text, carries integer, since date, source text, service text, operation text, description text, itsm_status text, registered_at timestamp without time zone, requester text, is_open boolean, assignee_id bigint, assignee_name text, to_contractor boolean, status text, priority smallint, responsible_id bigint, responsible_name text, taken_at timestamp with time zone, last_activity_at timestamp with time zone, returned_comment text, unread integer, stale_days integer, due_at timestamp without time zone, hold_reason text, hold_number text, pause_request text, pause_requested_at timestamp with time zone, work_days integer, safety boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select r.id, r.number, r.subject,
           (select count(*) from work_entries e where e.request_id = r.id),
           greatest((select max(s.work_date) from work_entries e join shifts s on s.id = e.shift_id where e.request_id = r.id),
                    (select max(s.work_date) from shift_requests x join shifts s on s.id = x.shift_id where x.request_id = r.id)),
           r.plan_minutes,
           (select sum(x.minutes)::int from shift_requests x where x.request_id = r.id),
           r.state,
           (select count(*)::int from shift_requests x where x.request_id = r.id and x.status = E'unfinished'),
           (select min(s.work_date) from shift_requests x join shifts s on s.id = x.shift_id where x.request_id = r.id),
           r.source, r.service, r.operation, r.description, r.itsm_status,
           r.registered_at, r.requester, r.is_open, r.assignee_id, a.display_name, r.to_contractor,
           r.status, r.priority, r.responsible_id, rp.display_name, r.taken_at, r.last_activity_at, r.returned_comment,
           public.request_unread(r.id, public.current_employee_id(), true),
           case when r.status = E'in_work' then public.working_days_since((coalesce(r.last_activity_at, r.taken_at) at time zone public.app_timezone())::date) else 0 end, r.due_at,
           r.hold_reason, (select h.number from requests h where h.id = r.hold_for), r.pause_request, r.pause_requested_at,
           case when r.status = E'in_work' then public.request_work_days(r.taken_at) end, r.safety
    from requests r
    left join employees a on a.id = r.assignee_id
    left join employees rp on rp.id = r.responsible_id
    where (p_status is distinct from E'open' or r.is_open)
      and (p_status is distinct from E'closed' or not r.is_open)
      and (p_lifecycle is null or r.status = p_lifecycle or p_lifecycle = E'pause_request' and r.pause_request is not null
               or p_lifecycle = E'materials' and r.status = E'paused' and r.hold_reason = E'materials'
               or p_lifecycle = E'stale' and r.status = E'in_work' and public.request_work_days(r.taken_at) > public.stale_work_days())
      and (p_priority is null or r.priority = p_priority)
      and (p_employee is null or r.responsible_id = p_employee or r.assignee_id = p_employee
           or exists (select 1 from request_members m where m.request_id = r.id and m.employee_id = p_employee))
      and public.search_words_match(public.normalize_search(
            r.number || E' ' || coalesce(r.subject, E'') || E' ' || coalesce(r.operation, E'') || E' ' || coalesce(r.description, E'')), q)
    order by r.is_open desc, (r.pause_request is not null) desc, (r.status = E'review') desc, r.safety desc nulls last, r.priority, greatest(
               (select max(s.work_date) from work_entries e join shifts s on s.id = e.shift_id where e.request_id = r.id)::timestamp,
               (select max(s.work_date) from shift_requests x join shifts s on s.id = x.shift_id where x.request_id = r.id)::timestamp,
               r.registered_at, r.created_at::timestamp) desc nulls last
    limit least(greatest(p_limit, 1), 300);
end $function$;

CREATE OR REPLACE FUNCTION public.initiator_requests(p_scope text, p_history boolean DEFAULT false)
 RETURNS TABLE(id bigint, number text, subject text, operation text, status text, priority smallint, place text, due_date date, materials text, urgent_reason text, created_at timestamp without time zone, creator_name text, master_name text, department_name text, can_cancel boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare
  me bigint := public.current_initiator_id();
  v_store smallint;
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = E'42501'; end if;
  if p_history then
    select coalesce(store_id, public.default_store_id()) into v_store from employees e where e.id = me;
    return query
      select r.id, r.number, r.subject, r.operation,
             case when r.is_open then r.status when r.status = E'cancelled' then E'cancelled' else E'closed' end, r.priority,
             r.place, r.due_at::date, r.materials, r.urgent_reason,
             r.registered_at, cr.display_name, m.display_name, d.name,
             false
      from requests r
      left join employees cr on cr.id = r.created_by
      left join employees m on m.id = r.assignee_id
      left join departments d on d.id = r.department_id
      where ((not r.is_open) or r.status = E'accepted')
        and case when p_scope = E'my' then r.created_by = me
                 when p_scope = E'department' then r.department_id is not null
                      and r.department_id = (select e.department_id from employees e where e.id = me)
                 else r.store_id = v_store end
      order by r.safety desc nulls last, r.priority, r.registered_at desc, r.id desc;
  else
    return query
      select r.id, r.number, r.subject, r.operation,
             case when r.is_open then r.status when r.status = E'cancelled' then E'cancelled' else E'closed' end, r.priority,
             r.place, r.due_at::date, r.materials, r.urgent_reason,
             r.registered_at, cr.display_name, m.display_name, d.name,
             r.is_open and r.status = E'waiting'
      from requests r
      left join employees cr on cr.id = r.created_by
      left join employees m on m.id = r.assignee_id
      left join departments d on d.id = r.department_id
      where r.is_open and r.status <> E'accepted'
        and case when p_scope = E'department'
                 then r.department_id is not null
                      and r.department_id = (select e.department_id from employees e where e.id = me)
                 else r.created_by = me end
      order by r.safety desc nulls last, r.priority, r.registered_at asc, r.id asc;
  end if;
end $function$;

