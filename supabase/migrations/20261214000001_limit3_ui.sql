-- limit3: request_card returns my_actives (all master in-work requests, up to 3) for client limit UI

CREATE OR REPLACE FUNCTION public.request_card(p_id bigint DEFAULT NULL::bigint, p_number text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  r public.requests;
begin
  perform public.assert_request_store(p_id, p_number);
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430'; end if;
  select * into r from public.requests x where ((p_id is not null and x.id = p_id) or (p_id is null and x.number = p_number))
    and (public.current_store_id() is null or x.store_id = public.current_store_id());
  if not found then return null; end if;
  return jsonb_build_object(
    E'id', r.id, E'number', r.number, E'source', r.source, E'subject', r.subject,
    E'service', r.service, E'operation', r.operation, E'description', r.description,
    E'registered_at', r.registered_at, E'due_at', r.due_at, E'requester_name', public.requester_short(r.requester),
    E'is_open', r.is_open, E'state', r.state, E'to_contractor', r.to_contractor,
    E'assignee_id', r.assignee_id, E'mine', coalesce(r.assignee_id = me, false),
    E'assignee_name', (select e.display_name from public.employees e where e.id = r.assignee_id),
    E'status', r.status, E'priority', r.priority, E'safety', r.safety, E'plan_minutes', r.plan_minutes,
    E'responsible_id', r.responsible_id,
    E'responsible_name', (select e.display_name from public.employees e where e.id = r.responsible_id),
    E'is_responsible', coalesce(r.responsible_id = me, false),
    E'taken_at', r.taken_at, E'is_planned', r.is_planned,
    E'can_edit_title', public.can_edit_request_title(r.id), E'title_edited_at', r.title_edited_at,
    E'open_asks', coalesce((select jsonb_agg(m.kind) from public.master_reports m where m.about_request = r.id and m.status in (E'new', E'read')
                           and m.author_id = public.current_employee_id()), E'[]'::jsonb),
    E'result_photos', coalesce((select jsonb_agg(jsonb_build_object(E'path', x.path, E'thumb_path', x.thumb_path, E'at', x.created_at) order by x.created_at, x.position)
                               from public.extra_photos x where x.owner_kind = E'result' and x.owner_id = r.id), E'[]'::jsonb), E'hold_reason', r.hold_reason, E'paused_at', r.paused_at,
    E'hold_number', (select h.number from public.requests h where h.id = r.hold_for),
    E'pause_request', r.pause_request, E'pause_requested_at', r.pause_requested_at,
    E'my_active', (select jsonb_build_object(E'id', a.id, E'number', a.number) from public.requests a
                  where a.responsible_id = me and a.status = E'in_work' and a.is_open limit 1),
    E'my_actives', coalesce((select jsonb_agg(jsonb_build_object(E'id', a2.id, E'number', a2.number) order by a2.taken_at, a2.id)
                  from public.requests a2
                  where a2.responsible_id = me and a2.status = E'in_work' and a2.is_open), E'[]'::jsonb), E'sent_at', r.sent_at, E'returned_comment', r.returned_comment,
    E'members', coalesce((select jsonb_agg(jsonb_build_object(E'id', e.id, E'name', e.display_name) order by e.display_name)
                         from public.request_members m join public.employees e on e.id = m.employee_id where m.request_id = r.id), E'[]'::jsonb),
    E'spent_minutes', (select coalesce(sum(x.minutes), 0) from public.shift_requests x where x.request_id = r.id),
    E'time_by_day', coalesce((select jsonb_agg(jsonb_build_object(E'work_date', s.work_date, E'shift_uuid', s.client_uuid, E'minutes', x.minutes, E'author', e.display_name)
                                              order by s.work_date)
                             from public.shift_requests x join public.shifts s on s.id = x.shift_id join public.employees e on e.id = s.author_id
                             where x.request_id = r.id and x.minutes > 0), E'[]'::jsonb),
    E'works', coalesce((
      select jsonb_agg(jsonb_build_object(
               E'id', w.id, E'department_id', w.department_id, E'price_item_id', w.price_item_id, E'unit_id', w.unit_id,
               E'integer_only', u.integer_only, E'note', w.note, E'category', p.category, E'custom', w.price_item_id is null,
               E'performer_ids', (select jsonb_agg(ep.employee_id order by ep.position) from public.entry_performers ep where ep.entry_id = w.id),
               E'can_edit', (public.my_editable_entry(w.id)).id is not null,
               E'work_date', s.work_date,
               E'shift_uuid', s.client_uuid, E'main_id', s.author_id, E'name', coalesce(p.short_name, w.custom_name),
               E'quantity', w.quantity, E'unit', u.code, E'status', w.status,
               E'performers', (select string_agg(e.display_name, E', ' order by ep.position)
                              from public.entry_performers ep join public.employees e on e.id = ep.employee_id
                              where ep.entry_id = w.id))
             order by s.work_date desc, w.position)
      from public.work_entries w
      join public.shifts s on s.id = w.shift_id
      join public.units u on u.id = w.unit_id
      left join public.price_items p on p.id = w.price_item_id
      where w.request_id = r.id), E'[]'::jsonb),
    E'events', coalesce((
      select jsonb_agg(jsonb_build_object(E'id', ev.id, E'edited', ev.edited_at is not null, E'deleted', ev.deleted_at is not null,
                                          E'kind', ev.kind, E'at', ev.created_at, E'from', ev.from_status, E'to', ev.to_status,
                                          E'comment', ev.comment, E'mine', ev.author_id = me,
                                          E'author', case when e.role = E'manager' then E'\u041c\u0412\u0421\u041e' else e.display_name end)
                       order by ev.created_at desc, ev.id desc)
      from public.request_events ev left join public.employees e on e.id = ev.author_id
      where ev.request_id = r.id), E'[]'::jsonb),
    E'files', coalesce((select jsonb_agg(jsonb_build_object(E'path', rf.path, E'name', rf.name, E'size_bytes', rf.size_bytes) order by rf.position)
                       from request_files rf where rf.request_id = r.id), E'[]'::jsonb)
  );
end $function$
