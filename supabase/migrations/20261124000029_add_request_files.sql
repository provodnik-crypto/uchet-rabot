-- up: initiator can attach files to an open request (own or department); request_card returns files
CREATE OR REPLACE FUNCTION public.add_request_files(p_request bigint, p_files jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare
  me bigint := public.current_initiator_id();
  r public.requests;
  v_emp public.employees;
  v_folder text;
  v_found boolean;
  v_pos int;
  v_n int := 0;
  f jsonb;
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = E'42501'; end if;
  select * into r from public.requests where id = p_request and is_open for update;
  if r.id is null then raise exception E'\u0417\u0430\u044f\u0432\u043a\u0430 \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u0430 \u0438\u043b\u0438 \u0437\u0430\u043a\u0440\u044b\u0442\u0430'; end if;
  select * into v_emp from public.employees where id = me;
  if r.created_by is distinct from me and
     (v_emp.department_id is null or r.department_id is null or r.department_id <> v_emp.department_id) then
    raise exception E'\u0424\u0430\u0439\u043b\u044b \u043c\u043e\u0436\u043d\u043e \u043f\u0440\u0438\u043a\u043b\u0430\u0434\u044b\u0432\u0430\u0442\u044c \u0442\u043e\u043b\u044c\u043a\u043e \u043a \u0437\u0430\u044f\u0432\u043a\u0435 \u0441\u0432\u043e\u0435\u0433\u043e \u043e\u0442\u0434\u0435\u043b\u0430';
  end if;
  if jsonb_typeof(p_files) is distinct from E'array' then raise exception E'\u041d\u0435 \u043f\u0435\u0440\u0435\u0434\u0430\u043d\u044b \u0444\u0430\u0439\u043b\u044b'; end if;
  if jsonb_array_length(p_files) > 5 then raise exception E'\u041d\u0435 \u0431\u043e\u043b\u044c\u0448\u0435 5 \u0444\u0430\u0439\u043b\u043e\u0432 \u0437\u0430 \u0440\u0430\u0437'; end if;
  v_folder := auth.uid()::text;
  v_pos := coalesce((select max(position) from public.request_files where request_id = r.id), 0);
  for f in select * from jsonb_array_elements(p_files) loop
    v_n := v_n + 1;
    if coalesce(f ->> E'path', E'') !~ E'^[0-9a-f-]{36}/[0-9a-f-]{36}\\.[a-z0-9]{1,8}$'
       or left(f ->> E'path', length(v_folder)) <> v_folder then
      raise exception E'\u0424\u0430\u0439\u043b \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d' using errcode = E'42501';
    end if;
    if to_regclass(E'storage.objects') is not null then
      execute E'select exists (select 1 from storage.objects where bucket_id = ''work-photos'' and name = $1)'
        into v_found using f ->> E'path';
      if not v_found then raise exception E'\u0424\u0430\u0439\u043b \u0435\u0449\u0451 \u043d\u0435 \u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d, \u043d\u0430\u0436\u043c\u0438\u0442\u0435 \u00ab\u041f\u043e\u0432\u0442\u043e\u0440\u0438\u0442\u044c\u00bb'; end if;
    end if;
    insert into public.request_files (request_id, position, path, name, size_bytes, uploaded_by)
    values (r.id, v_pos + v_n, f ->> E'path', coalesce(nullif(f ->> E'name', E''), E'\u0434\u043e\u043a\u0443\u043c\u0435\u043d\u0442'),
            nullif(f ->> E'size_bytes', E'')::bigint, me)
    on conflict (path) do nothing;
  end loop;
  return v_n;
end $function$;
CREATE OR REPLACE FUNCTION public.request_card(p_id bigint DEFAULT NULL::bigint, p_number text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  r public.requests;
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430'; end if;
  select * into r from public.requests x where (p_id is not null and x.id = p_id) or (p_id is null and x.number = p_number);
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
                  where a.responsible_id = me and a.status = E'in_work' and a.is_open limit 1), E'sent_at', r.sent_at, E'returned_comment', r.returned_comment,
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
end $function$;

