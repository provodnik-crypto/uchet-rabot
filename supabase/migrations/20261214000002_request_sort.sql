-- request sort: overdue (due_at) and urgent above, stale in-work rises inside priority, oldest first (was newest first)

-- ===== public.open_requests(text, text, integer) =====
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
             (r.due_at is not null and r.due_at < (now() at time zone public.app_timezone())) desc,
             r.priority, coalesce(r.registered_at, r.created_at) asc nulls last, r.id asc
    limit least(greatest(p_limit, 1), 500);
end $function$


-- ===== public.list_requests(text, integer, text, text, smallint, bigint) =====
CREATE OR REPLACE FUNCTION public.list_requests(q text DEFAULT ''::text, p_limit integer DEFAULT 100, p_status text DEFAULT 'all'::text, p_lifecycle text DEFAULT NULL::text, p_priority smallint DEFAULT NULL::smallint, p_employee bigint DEFAULT NULL::bigint)
 RETURNS TABLE(id bigint, number text, subject text, entries bigint, last_work_date date, plan_minutes integer, spent_minutes integer, state text, carries integer, since date, source text, service text, operation text, description text, itsm_status text, registered_at timestamp without time zone, requester text, is_open boolean, assignee_id bigint, assignee_name text, to_contractor boolean, status text, priority smallint, responsible_id bigint, responsible_name text, taken_at timestamp with time zone, last_activity_at timestamp with time zone, returned_comment text, unread integer, stale_days integer, due_at timestamp without time zone, hold_reason text, hold_number text, pause_request text, pause_requested_at timestamp with time zone, work_days integer, safety boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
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
    where r.store_id = public.current_store_id()
      and (p_status is distinct from E'open' or r.is_open)
      and (p_status is distinct from E'closed' or not r.is_open)
      and (p_lifecycle is null or r.status = p_lifecycle or p_lifecycle = E'pause_request' and r.pause_request is not null
               or p_lifecycle = E'materials' and r.status = E'paused' and r.hold_reason = E'materials'
               or p_lifecycle = E'stale' and r.status = E'in_work' and public.request_work_days(r.taken_at) > public.stale_work_days())
      and (p_priority is null or r.priority = p_priority)
      and (p_employee is null or r.responsible_id = p_employee or r.assignee_id = p_employee
           or exists (select 1 from request_members m where m.request_id = r.id and m.employee_id = p_employee))
      and public.search_words_match(public.normalize_search(
            r.number || E' ' || coalesce(r.subject, E'') || E' ' || coalesce(r.operation, E'') || E' ' || coalesce(r.description, E'')), q)
    order by r.is_open desc, (r.pause_request is not null) desc, (r.status = E'review') desc,
             (r.due_at is not null and r.due_at < (now() at time zone public.app_timezone())) desc,
             (r.priority = 1) desc, r.safety desc nulls last, r.priority,
             (r.status = E'in_work' and public.request_work_days(r.taken_at) > public.stale_work_days()) desc,
             coalesce(r.registered_at, r.created_at) asc nulls last, r.id asc
    limit least(greatest(p_limit, 1), 300);
end $function$
