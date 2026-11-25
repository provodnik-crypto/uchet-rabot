-- up: manual/itsm requests get creator department; backfill old rows
CREATE OR REPLACE FUNCTION public.create_manual_request(p_title text, p_details text DEFAULT NULL::text, p_assignee bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_manager boolean := public.is_manager();
  v_busy boolean := false;
  v_store smallint;
  v_dept smallint;
  v_id bigint;
  v_number text;
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = E'42501'; end if;
  if not v_manager then raise exception E'\u0421\u043e\u0437\u0434\u0430\u0432\u0430\u0442\u044c \u0437\u0430\u044f\u0432\u043a\u0438 \u043c\u043e\u0436\u0435\u0442 \u0442\u043e\u043b\u044c\u043a\u043e \u041c\u0412\u0421\u041e. \u0421\u043e\u043e\u0431\u0449\u0438\u0442\u0435 \u0435\u043c\u0443: \u00ab\u0417\u0430\u044f\u0432\u043a\u0438\u00bb \u2192 \u00ab\u0421\u043e\u043e\u0431\u0449\u0438\u0442\u044c \u041c\u0412\u0421\u041e\u00bb.'; end if;
  if length(trim(coalesce(p_title, E''))) < 3 then raise exception E'\u041d\u0430\u043f\u0438\u0448\u0438\u0442\u0435, \u0447\u0442\u043e \u043d\u0443\u0436\u043d\u043e \u0441\u0434\u0435\u043b\u0430\u0442\u044c'; end if;
  if length(trim(p_title)) > 200 then raise exception E'\u0421\u043b\u0438\u0448\u043a\u043e\u043c \u0434\u043b\u0438\u043d\u043d\u043e: \u0434\u043e 200 \u0437\u043d\u0430\u043a\u043e\u0432, \u043f\u043e\u0434\u0440\u043e\u0431\u043d\u043e\u0441\u0442\u0438 \u2014 \u043d\u0438\u0436\u0435'; end if;
  if p_assignee is not null and (not v_manager or not exists (
    select 1 from employees where id = p_assignee and is_active and role = E'master')) then
    raise exception E'\u041d\u0430\u0437\u043d\u0430\u0447\u0438\u0442\u044c \u043c\u043e\u0436\u0435\u0442 \u0442\u043e\u043b\u044c\u043a\u043e \u041c\u0412\u0421\u041e \u2014 \u0438 \u0442\u043e\u043b\u044c\u043a\u043e \u043c\u0430\u0441\u0442\u0435\u0440\u0443';
  end if;
  if not v_manager then
    perform 1 from employees where id = me for update;
    v_busy := (public.active_request_of(me)).id is not null;
  end if;
  select coalesce(e.store_id, public.default_store_id()), e.department_id into v_store, v_dept from employees e where e.id = me;
  v_number := nextval(E'public.manual_request_seq')::text;
  insert into requests (number, source, store_id, department_id, operation, subject, description, registered_at, created_by,
                        status, responsible_id, taken_at, assignee_id, last_activity_at)
  values (v_number, E'manual', v_store, v_dept, trim(p_title), trim(p_title), nullif(trim(coalesce(p_details, E'')), E''),
          (now() at time zone public.app_timezone()), me,
          case when v_manager or v_busy then E'waiting' else E'in_work' end,
          case when v_manager or v_busy then null else me end,
          case when v_manager or v_busy then null else now() end,
          case when v_busy then me else p_assignee end, now())
  returning id into v_id;
  insert into request_events (request_id, kind, author_id, to_status, comment)
  values (v_id, E'create', me, case when v_manager or v_busy then E'waiting' else E'in_work' end, E'\u0417\u0430\u044f\u0432\u043a\u0430 \u2116 ' || v_number);
  if not v_manager and not v_busy then
    insert into request_events (request_id, kind, author_id, from_status, to_status) values (v_id, E'take', me, E'waiting', E'in_work');
  elsif v_busy then
    insert into request_events (request_id, kind, author_id, comment)
    values (v_id, E'assign', me, E'\u041d\u0430\u0437\u043d\u0430\u0447\u0435\u043d\u0430 \u0441\u0435\u0431\u0435: \u0432\u043e\u0437\u044c\u043c\u0451\u0442\u0435 \u043f\u043e\u0441\u043b\u0435 \u0442\u0435\u043a\u0443\u0449\u0435\u0439 \u0437\u0430\u044f\u0432\u043a\u0438');
  elsif p_assignee is not null then
    insert into request_events (request_id, kind, author_id, comment)
    values (v_id, E'assign', me, E'\u041d\u0430\u0437\u043d\u0430\u0447\u0435\u043d\u0430: ' || (select display_name from employees where id = p_assignee));
  end if;
  return jsonb_build_object(E'id', v_id, E'number', v_number, E'queued', v_busy);
end $function$;


CREATE OR REPLACE FUNCTION public.request_import_apply(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_import bigint;
  v_new int;
  v_closed int := 0;
  v_bad text;
begin
  perform public.require_manager();
  if jsonb_typeof(p -> E'rows') is distinct from E'array' then raise exception E'\u041d\u0435\u0442 \u0441\u0442\u0440\u043e\u043a \u0434\u043b\u044f \u0437\u0430\u0433\u0440\u0443\u0437\u043a\u0438'; end if;

  select x ->> E'store_code' into v_bad
  from jsonb_array_elements(p -> E'rows') x
  where not exists (select 1 from stores s where s.code = x ->> E'store_code' and s.is_active)
  limit 1;
  if found then raise exception E'\u041c\u0430\u0433\u0430\u0437\u0438\u043d\u0430 % \u043d\u0435\u0442 \u0432 \u0441\u043f\u0440\u0430\u0432\u043e\u0447\u043d\u0438\u043a\u0435', coalesce(v_bad, E'(\u043f\u0443\u0441\u0442\u043e)'); end if;

  insert into request_imports (created_by, window_from, window_to, file_rows, new_rows, existing_rows,
                               outside_rows, error_rows, closed_rows)
  values (me, nullif(p ->> E'window_from', E'')::date, nullif(p ->> E'window_to', E'')::date,
          coalesce((p ->> E'file_rows')::int, 0), 0, coalesce((p ->> E'existing_rows')::int, 0),
          coalesce((p ->> E'outside_rows')::int, 0), coalesce((p ->> E'error_rows')::int, 0), 0)
  returning id into v_import;

  with ins as (
    insert into requests (number, source, store_id, department_id, service, operation, description, subject, itsm_status,
                          registered_at, requester, created_by, import_id, due_at)
    select x ->> E'number', E'itsm', s.id, (select e.department_id from employees e where e.id = me),
           nullif(trim(x ->> E'service'), E''), nullif(trim(x ->> E'operation'), E''),
           nullif(trim(x ->> E'description'), E''), nullif(trim(x ->> E'operation'), E''),
           nullif(trim(x ->> E'status'), E''), (x ->> E'registered_at')::timestamp,
           nullif(trim(x ->> E'requester'), E''), me, v_import, nullif(x ->> E'due_at', E'')::timestamp
    from jsonb_array_elements(p -> E'rows') x
    join stores s on s.code = x ->> E'store_code'
    on conflict (number) do nothing
    returning 1
  )
  select count(*) into v_new from ins;

  if jsonb_typeof(p -> E'due_updates') = E'array' then
    update requests r set due_at = (x ->> E'due_at')::timestamp
    from jsonb_array_elements(p -> E'due_updates') x
    where r.number = x ->> E'number' and r.source = E'itsm' and nullif(x ->> E'due_at', E'') is not null
      and r.due_at is distinct from (x ->> E'due_at')::timestamp;
  end if;

  if jsonb_typeof(p -> E'close_ids') = E'array' then
    update requests r set is_open = false, closed_at = now(), closed_by = me
    where r.id in (select (v)::bigint from jsonb_array_elements_text(p -> E'close_ids') v)
      and r.source = E'itsm' and r.is_open and r.status not in (E'in_work', E'paused', E'review');
    get diagnostics v_closed = row_count;
  end if;

  update request_imports set new_rows = v_new, closed_rows = v_closed,
         existing_rows = existing_rows + (jsonb_array_length(p -> E'rows') - v_new)
  where id = v_import;
  return jsonb_build_object(E'import_id', v_import, E'inserted', v_new,
                            E'skipped', jsonb_array_length(p -> E'rows') - v_new, E'closed', v_closed);
end $function$;


update requests r set department_id = (select e.department_id from employees e where e.id = r.created_by)
  where r.department_id is null and exists (select 1 from employees e where e.id = r.created_by and e.department_id is not null);