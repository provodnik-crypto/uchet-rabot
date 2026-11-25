-- up: paused requests in a separate tab; hold reason visible to initiator
drop function if exists open_requests(text,text,integer);
CREATE OR REPLACE FUNCTION public.open_requests(q text DEFAULT E''::text, p_filter text DEFAULT E'all'::text, p_limit integer DEFAULT 300)
 RETURNS TABLE(id bigint, number text, service text, operation text, description text, registered_at timestamp without time zone, requester_name text, assignee_id bigint, assignee_name text, to_contractor boolean, mine boolean, status text, priority smallint, responsible_id bigint, responsible_name text, plan_minutes integer, spent_minutes integer, returned boolean, member boolean, unread integer, due_at timestamp without time zone, hold_reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_store smallint;
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430'; end if;
  select coalesce(e.store_id, public.default_store_id()) into v_store from employees e where e.id = me;
  return query
    select r.id, r.number, r.service, r.operation, r.description, r.registered_at,
           public.requester_short(r.requester), r.assignee_id, a.display_name, r.to_contractor,
           coalesce(r.assignee_id = me, false) or coalesce(r.responsible_id = me, false),
           r.status, r.priority, r.responsible_id, rp.display_name, r.plan_minutes,
           (select coalesce(sum(x.minutes), 0)::int from shift_requests x where x.request_id = r.id),
           r.returned_comment is not null,
           exists (select 1 from request_members m where m.request_id = r.id and m.employee_id = me),
           public.request_unread(r.id, me, false), r.due_at, r.hold_reason
    from requests r
    left join employees a on a.id = r.assignee_id
    left join employees rp on rp.id = r.responsible_id
    where r.is_open and r.status <> E'accepted'
      and (r.store_id = v_store or r.responsible_id = me)
      and (p_filter is distinct from E'mine' or r.assignee_id = me or r.responsible_id = me
           or exists (select 1 from request_members m where m.request_id = r.id and m.employee_id = me))
      and (p_filter is distinct from E'contractor' or r.status = E'contractor')
      and ((p_filter = E'paused' and r.status = E'paused') or (p_filter is distinct from E'paused' and r.status <> E'paused'))
      and public.search_words_match(public.normalize_search(
            r.number || E' ' || coalesce(r.operation, E'') || E' ' || coalesce(r.description, E'') || E' ' || coalesce(r.service, E'')), q)
    order by (coalesce(r.assignee_id = me, false) or coalesce(r.responsible_id = me, false)) desc,
             r.priority, r.registered_at desc nulls last, r.id desc
    limit least(greatest(p_limit, 1), 500);
end $function$;

drop function if exists initiator_requests(text,boolean);
CREATE OR REPLACE FUNCTION public.initiator_requests(p_scope text, p_history boolean DEFAULT false)
 RETURNS TABLE(id bigint, number text, subject text, operation text, status text, priority smallint, place text, due_date date, materials text, urgent_reason text, created_at timestamp without time zone, creator_name text, master_name text, department_name text, can_cancel boolean, hold_reason text)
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
             false, r.hold_reason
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
             r.is_open and r.status = E'waiting', r.hold_reason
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

CREATE OR REPLACE FUNCTION public.initiator_request_card(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare me bigint := public.current_initiator_id();
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = E'42501'; end if;
  return (
    select jsonb_build_object(
      E'id', r.id, E'number', r.number, E'subject', r.subject, E'operation', r.operation,
      E'status', case when r.is_open then r.status when r.status = E'cancelled' then E'cancelled' else E'closed' end,
      E'priority', r.priority, E'hold_reason', r.hold_reason, E'place', r.place, E'materials', r.materials,
      E'urgent_reason', r.urgent_reason, E'due_at', r.due_at, E'registered_at', r.registered_at,
      E'creator_name', cr.display_name, E'master_name', m.display_name, E'department_name', d.name,
      E'is_mine', r.created_by = me,
      E'close_comment', (select e.comment from request_events e
                        where e.request_id = r.id and e.kind in (E'cancel', E'close') order by e.id desc limit 1),
      E'can_cancel', r.is_open and r.status = E'waiting' and r.created_by = me,
      E'photos', coalesce((select jsonb_agg(jsonb_build_object(E'path', x.path, E'thumb_path', x.thumb_path) order by x.position)
                          from extra_photos x where x.owner_kind = E'request' and x.owner_id = r.id), E'[]'::jsonb))
    from requests r
    left join employees cr on cr.id = r.created_by
    left join employees m on m.id = r.assignee_id
    left join departments d on d.id = r.department_id
    where r.id = p_id
      and (r.created_by = me
           or exists (select 1 from employees e where e.id = me and e.department_id is not null
                      and r.department_id = e.department_id)));
end $function$;

