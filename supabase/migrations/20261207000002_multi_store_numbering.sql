-- Миграция 35 (этап 1): нумерация заявок на магазин.
-- create_manual_request / start_planned_work / create_initiator_request (обе перегрузки)
-- берут номер из счётчика своего магазина (next_request_number) вместо общей последовательности.
-- Уникальность номера — в паре (store_id, number): у каждого магазина счёт с 1.
-- Тюмень 1 продолжает существующую нумерацию (счётчик = 209).
-- Откат: supabase/rollback/20261207000002_multi_store_numbering_down.sql

CREATE OR REPLACE FUNCTION public.create_manual_request(p_title text, p_details text DEFAULT NULL::text, p_assignee bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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
  v_number := public.next_request_number(v_store);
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

CREATE OR REPLACE FUNCTION public.start_planned_work(p_title text, p_details text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_store smallint;
  v_id bigint;
  v_number text;
begin
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if length(trim(coalesce(p_title, ''))) < 3 then raise exception 'Напишите, что за работа'; end if;
  if length(trim(p_title)) > 200 then raise exception 'Слишком длинно: до 200 знаков, подробности — ниже'; end if;
  perform public.assert_free(me, null, true);
  select coalesce(e.store_id, public.default_store_id()) into v_store from employees e where e.id = me;
  v_number := public.next_request_number(v_store);
  insert into requests (number, source, store_id, operation, subject, description, registered_at, created_by,
                        status, responsible_id, taken_at, assignee_id, last_activity_at, is_planned)
  values (v_number, 'manual', v_store, trim(p_title), trim(p_title), nullif(trim(coalesce(p_details, '')), ''),
          (now() at time zone public.app_timezone()), me, 'in_work', me, now(), me, now(), true)
  returning id into v_id;
  insert into request_events (request_id, kind, author_id, to_status, comment)
  values (v_id, 'create', me, 'in_work', 'Плановая работа № ' || v_number);
  insert into request_events (request_id, kind, author_id, from_status, to_status) values (v_id, 'take', me, 'waiting', 'in_work');
  return jsonb_build_object('id', v_id, 'number', v_number);
end $function$;

CREATE OR REPLACE FUNCTION public.create_initiator_request(p_category text, p_description text, p_department_id smallint, p_place text, p_due date DEFAULT NULL::date, p_urgent boolean DEFAULT false, p_urgent_reason text DEFAULT NULL::text, p_materials text DEFAULT NULL::text, p_photos jsonb DEFAULT '[]'::jsonb, p_safety boolean DEFAULT false, p_files jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_initiator_id();
  v_cat text := trim(coalesce(p_category, E''));
  v_desc text; v_place text; v_mat text;
  v_store smallint; v_dept smallint; v_id bigint; v_number text;
  v_has_storage boolean := to_regclass(E'storage.objects') is not null;
  v_found boolean; v_folder text; ph jsonb; f jsonb; v_n int := 0;
  v_pen_id bigint; v_pen_number text; v_out_cnt int;
  v_categories text[] := array[E'\u0414\u0435\u043c\u043e\u043d\u0442\u0430\u0436', E'\u0417\u0430\u043c\u0435\u043d\u0430', E'\u0420\u0435\u043c\u043e\u043d\u0442', E'\u041e\u043a\u043b\u0435\u0439\u043a\u0430', E'\u0420\u0430\u0437\u043c\u0435\u0449\u0435\u043d\u0438\u0435', E'\u041f\u043e\u043a\u0440\u0430\u0441\u043a\u0430', E'\u0421\u0431\u043e\u0440\u043a\u0430', E'\u0414\u0440\u0443\u0433\u043e\u0435'];
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = E'42501'; end if;
  select count(*) into v_out_cnt
    from requests r
    where r.created_by = me
      and (r.is_open
           or (r.status = E'accepted'
               and not exists (select 1 from request_ratings g where g.request_id = r.id)));
  select r.id, r.number into v_pen_id, v_pen_number
    from requests r
    where r.created_by = me and r.status = E'accepted'
      and not exists (select 1 from request_ratings g where g.request_id = r.id)
    order by r.registered_at asc limit 1;
  if v_out_cnt >= 3 then
    if v_pen_id is not null then raise exception E'\u0421\u043d\u0430\u0447\u0430\u043b\u0430 \u043e\u0446\u0435\u043d\u0438\u0442\u0435 \u0437\u0430\u044f\u0432\u043a\u0443 \u2116 %', v_pen_number; end if;
    raise exception E'\u0423 \u0432\u0430\u0441 \u0443\u0436\u0435 3 \u0437\u0430\u044f\u0432\u043a\u0438 \u043e\u0434\u043d\u043e\u0432\u0440\u0435\u043c\u0435\u043d\u043d\u043e \u2014 \u0434\u043e\u0436\u0434\u0438\u0442\u0435\u0441\u044c \u0437\u0430\u043a\u0440\u044b\u0442\u0438\u044f \u043e\u0434\u043d\u043e\u0439 \u0438\u0437 \u043d\u0438\u0445';
  end if;
  if not exists (select 1 from initiator_contacts c where c.employee_id = me and coalesce(c.mobile, E'') <> E'')
     and not exists (select 1 from employees e where e.id = me and coalesce(e.work_phone, E'') <> E'') then
    raise exception E'\u0421\u043d\u0430\u0447\u0430\u043b\u0430 \u0443\u043a\u0430\u0436\u0438\u0442\u0435 \u0441\u0432\u043e\u0439 \u043c\u043e\u0431\u0438\u043b\u044c\u043d\u044b\u0439 \u0432 \u043f\u0440\u043e\u0444\u0438\u043b\u0435 \u2014 \u043c\u0430\u0441\u0442\u0435\u0440 \u0434\u043e\u043b\u0436\u0435\u043d \u0443\u043c\u0435\u0442\u044c \u0432\u0430\u043c \u043f\u043e\u0437\u0432\u043e\u043d\u0438\u0442\u044c';
  end if;
  if not (v_cat = any (v_categories)) then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435 \u043a\u0430\u0442\u0435\u0433\u043e\u0440\u0438\u044e \u0437\u0430\u044f\u0432\u043a\u0438'; end if;
  v_desc := trim(regexp_replace(coalesce(p_description, E''), E'\\s+', E' ', E'g'));
  if length(v_desc) < 3 then raise exception E'\u041e\u043f\u0438\u0448\u0438\u0442\u0435 \u0437\u0430\u0434\u0430\u0447\u0443'; end if;
  if length(v_desc) > 200 then raise exception E'\u0421\u043b\u0438\u0448\u043a\u043e\u043c \u0434\u043b\u0438\u043d\u043d\u043e: \u0434\u043e 200 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
  perform public.assert_clean_text(v_desc, E'\u0412 \u043e\u043f\u0438\u0441\u0430\u043d\u0438\u0438');
  select id into v_dept from departments
    where id = coalesce(p_department_id, (select department_id from employees where id = me)) and is_active;
  if v_dept is null then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435 \u043e\u0442\u0434\u0435\u043b'; end if;
  v_place := nullif(trim(regexp_replace(coalesce(p_place, E''), E'\\s+', E' ', E'g')), E'');
  if v_place is null then raise exception E'\u0423\u043a\u0430\u0436\u0438\u0442\u0435 \u043c\u0435\u0441\u0442\u043e \u043f\u0440\u043e\u0432\u0435\u0434\u0435\u043d\u0438\u044f \u0440\u0430\u0431\u043e\u0442 (\u0430\u043b\u043b\u0435\u044f, \u043f\u043e\u0434\u0438\u0443\u043c, \u0431\u043e\u043a\u0441)'; end if;
  perform public.assert_clean_text(v_place, E'\u0412 \u043c\u0435\u0441\u0442\u0435 \u043f\u0440\u043e\u0432\u0435\u0434\u0435\u043d\u0438\u044f \u0440\u0430\u0431\u043e\u0442');
  v_mat := nullif(trim(regexp_replace(coalesce(p_materials, E''), E'\\s+', E' ', E'g')), E'');
  if length(coalesce(v_mat, E'')) > 300 then raise exception E'\u041c\u0430\u0442\u0435\u0440\u0438\u0430\u043b\u044b: \u0434\u043e 300 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
  perform public.assert_clean_text(v_mat, E'\u0412 \u043c\u0430\u0442\u0435\u0440\u0438\u0430\u043b\u0430\u0445');
  if coalesce(jsonb_array_length(p_photos), 0) < 1 then raise exception E'\u0414\u043e\u0431\u0430\u0432\u044c\u0442\u0435 \u0444\u043e\u0442\u043e (\u043c\u0438\u043d\u0438\u043c\u0443\u043c 1)'; end if;
  if jsonb_array_length(p_photos) > 3 then raise exception E'\u041d\u0435 \u0431\u043e\u043b\u044c\u0448\u0435 3 \u0444\u043e\u0442\u043e'; end if;
  v_folder := auth.uid()::text || E'/';
  for ph in select * from jsonb_array_elements(p_photos) loop
    if coalesce(ph ->> E'path', E'') !~ E'^[0-9a-f-]{36}/[0-9a-f-]{36}\\.jpg$'
       or coalesce(ph ->> E'thumb_path', E'') !~ E'^[0-9a-f-]{36}/[0-9a-f-]{36}_t\\.jpg$'
       or left(ph ->> E'path', length(v_folder)) <> v_folder
       or left(ph ->> E'thumb_path', length(v_folder)) <> v_folder then
      raise exception E'\u0424\u043e\u0442\u043e \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u043e' using errcode = E'42501';
    end if;
    if v_has_storage then
      execute E'select exists (select 1 from storage.objects where bucket_id = ''work-photos'' and name = $1)'
        into v_found using ph ->> E'path';
      if not v_found then raise exception E'\u0424\u043e\u0442\u043e \u0435\u0449\u0451 \u043d\u0435 \u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d\u043e, \u043d\u0430\u0436\u043c\u0438\u0442\u0435 \u00ab\u041f\u043e\u0432\u0442\u043e\u0440\u0438\u0442\u044c\u00bb'; end if;
    end if;
  end loop;
  if jsonb_array_length(p_files) > 5 then raise exception E'\u041d\u0435 \u0431\u043e\u043b\u044c\u0448\u0435 5 \u0444\u0430\u0439\u043b\u043e\u0432'; end if;
  for f in select * from jsonb_array_elements(p_files) loop
    if coalesce(f ->> E'path', E'') !~ E'^[0-9a-f-]{36}/[0-9a-f-]{36}\\.[a-z0-9]{1,8}$'
       or left(f ->> E'path', length(v_folder)) <> v_folder then
      raise exception E'\u0424\u0430\u0439\u043b \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d' using errcode = E'42501';
    end if;
    if v_has_storage then
      execute E'select exists (select 1 from storage.objects where bucket_id = ''work-photos'' and name = $1)'
        into v_found using f ->> E'path';
      if not v_found then raise exception E'\u0424\u0430\u0439\u043b \u0435\u0449\u0451 \u043d\u0435 \u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d, \u043d\u0430\u0436\u043c\u0438\u0442\u0435 \u00ab\u041f\u043e\u0432\u0442\u043e\u0440\u0438\u0442\u044c\u00bb'; end if;
    end if;
  end loop;
  select coalesce(store_id, public.default_store_id()) into v_store from employees where id = me;
  v_number := public.next_request_number(v_store);
  insert into requests (number, source, store_id, operation, subject, description, registered_at, created_by,
                        status, priority, due_at, department_id, place, materials, urgent_reason, safety, last_activity_at)
  values (v_number, E'initiator', v_store, v_cat, v_desc, null,
          (now() at time zone public.app_timezone()), me, E'waiting',
          case when p_urgent then 1 else 3 end,
          p_due::timestamp, v_dept, v_place, v_mat, null,
          coalesce(p_safety, false), now())
  returning id into v_id;
  v_n := 0;
  for ph in select * from jsonb_array_elements(p_photos) loop
    v_n := v_n + 1;
    insert into extra_photos (owner_kind, owner_id, position, path, thumb_path, width, height, size_bytes, uploaded_by)
    values (E'request', v_id, v_n, ph ->> E'path', ph ->> E'thumb_path',
            nullif(ph ->> E'width', E'')::int, nullif(ph ->> E'height', E'')::int, nullif(ph ->> E'size_bytes', E'')::int, me)
    on conflict (path) do nothing;
    delete from photo_trash where path in (ph ->> E'path', ph ->> E'thumb_path');
  end loop;
  v_n := 0;
  for f in select * from jsonb_array_elements(p_files) loop
    v_n := v_n + 1;
    insert into request_files (request_id, position, path, name, size_bytes, uploaded_by)
    values (v_id, v_n, f ->> E'path', coalesce(nullif(f ->> E'name', E''), E'\u0434\u043e\u043a\u0443\u043c\u0435\u043d\u0442'),
            nullif(f ->> E'size_bytes', E'')::bigint, me)
    on conflict (path) do nothing;
  end loop;
  insert into request_events (request_id, kind, author_id, to_status, comment)
  values (v_id, E'create', me, E'waiting', E'\u0417\u0430\u044f\u0432\u043a\u0430 \u2116 ' || v_number);
  return jsonb_build_object(E'id', v_id, E'number', v_number);
end $function$;

CREATE OR REPLACE FUNCTION public.create_initiator_request(p_category text, p_description text, p_department_id smallint, p_place text, p_due date DEFAULT NULL::date, p_urgent boolean DEFAULT false, p_urgent_reason text DEFAULT NULL::text, p_materials text DEFAULT NULL::text, p_photos jsonb DEFAULT '[]'::jsonb, p_files jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_initiator_id();
  v_cat text := trim(coalesce(p_category, E''));
  v_desc text; v_place text; v_mat text; v_reason text;
  v_store smallint; v_dept smallint; v_id bigint; v_number text;
  v_has_storage boolean := to_regclass(E'storage.objects') is not null;
  v_found boolean; v_folder text; ph jsonb; f jsonb; v_n int := 0;
  v_pen_id bigint; v_pen_number text; v_out_cnt int;
  v_categories text[] := array[E'\u0414\u0435\u043c\u043e\u043d\u0442\u0430\u0436', E'\u0417\u0430\u043c\u0435\u043d\u0430', E'\u0420\u0435\u043c\u043e\u043d\u0442', E'\u041e\u043a\u043b\u0435\u0439\u043a\u0430', E'\u0420\u0430\u0437\u043c\u0435\u0449\u0435\u043d\u0438\u0435', E'\u041f\u043e\u043a\u0440\u0430\u0441\u043a\u0430', E'\u0421\u0431\u043e\u0440\u043a\u0430', E'\u0414\u0440\u0443\u0433\u043e\u0435'];
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = E'42501'; end if;
  select count(*) into v_out_cnt
    from requests r
    where r.created_by = me
      and (r.is_open
           or (r.status = E'accepted'
               and not exists (select 1 from request_ratings g where g.request_id = r.id)));
  select r.id, r.number into v_pen_id, v_pen_number
    from requests r
    where r.created_by = me and r.status = E'accepted'
      and not exists (select 1 from request_ratings g where g.request_id = r.id)
    order by r.registered_at asc limit 1;
  if v_out_cnt >= 3 then
    if v_pen_id is not null then raise exception E'\u0421\u043d\u0430\u0447\u0430\u043b\u0430 \u043e\u0446\u0435\u043d\u0438\u0442\u0435 \u0437\u0430\u044f\u0432\u043a\u0443 \u2116 %', v_pen_number; end if;
    raise exception E'\u0423 \u0432\u0430\u0441 \u0443\u0436\u0435 3 \u0437\u0430\u044f\u0432\u043a\u0438 \u043e\u0434\u043d\u043e\u0432\u0440\u0435\u043c\u0435\u043d\u043d\u043e \u2014 \u0434\u043e\u0436\u0434\u0438\u0442\u0435\u0441\u044c \u0437\u0430\u043a\u0440\u044b\u0442\u0438\u044f \u043e\u0434\u043d\u043e\u0439 \u0438\u0437 \u043d\u0438\u0445';
  end if;
  if not exists (select 1 from initiator_contacts c where c.employee_id = me and coalesce(c.mobile, E'') <> E'')
     and not exists (select 1 from employees e where e.id = me and coalesce(e.work_phone, E'') <> E'') then
    raise exception E'\u0421\u043d\u0430\u0447\u0430\u043b\u0430 \u0443\u043a\u0430\u0436\u0438\u0442\u0435 \u0441\u0432\u043e\u0439 \u043c\u043e\u0431\u0438\u043b\u044c\u043d\u044b\u0439 \u0432 \u043f\u0440\u043e\u0444\u0438\u043b\u0435 \u2014 \u043c\u0430\u0441\u0442\u0435\u0440 \u0434\u043e\u043b\u0436\u0435\u043d \u0443\u043c\u0435\u0442\u044c \u0432\u0430\u043c \u043f\u043e\u0437\u0432\u043e\u043d\u0438\u0442\u044c';
  end if;
  if not (v_cat = any (v_categories)) then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435, \u0447\u0442\u043e \u043d\u0443\u0436\u043d\u043e \u0441\u0434\u0435\u043b\u0430\u0442\u044c'; end if;
  v_desc := trim(regexp_replace(coalesce(p_description, E''), E'\\s+', E' ', E'g'));
  if length(v_desc) < 3 then raise exception E'\u041e\u043f\u0438\u0448\u0438\u0442\u0435 \u0437\u0430\u0434\u0430\u0447\u0443'; end if;
  if length(v_desc) > 200 then raise exception E'\u0421\u043b\u0438\u0448\u043a\u043e\u043c \u0434\u043b\u0438\u043d\u043d\u043e: \u0434\u043e 200 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
  perform public.assert_clean_text(v_desc, E'\u0412 \u043e\u043f\u0438\u0441\u0430\u043d\u0438\u0438');
  select id into v_dept from departments
    where id = coalesce(p_department_id, (select department_id from employees where id = me)) and is_active;
  if v_dept is null then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435 \u043e\u0442\u0434\u0435\u043b'; end if;
  v_place := nullif(trim(regexp_replace(coalesce(p_place, E''), E'\\s+', E' ', E'g')), E'');
  if v_place is null then raise exception E'\u0423\u043a\u0430\u0436\u0438\u0442\u0435, \u0433\u0434\u0435 \u0438\u043c\u0435\u043d\u043d\u043e (\u0430\u043b\u043b\u0435\u044f, \u043f\u043e\u0434\u0438\u0443\u043c, \u0431\u043e\u043a\u0441)'; end if;
  perform public.assert_clean_text(v_place, E'\u0412 \u043f\u043e\u043b\u0435 \u00ab\u0433\u0434\u0435\u00bb');
  v_mat := nullif(trim(regexp_replace(coalesce(p_materials, E''), E'\\s+', E' ', E'g')), E'');
  if length(coalesce(v_mat, E'')) > 300 then raise exception E'\u041c\u0430\u0442\u0435\u0440\u0438\u0430\u043b\u044b: \u0434\u043e 300 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
  perform public.assert_clean_text(v_mat, E'\u0412 \u043c\u0430\u0442\u0435\u0440\u0438\u0430\u043b\u0430\u0445');
  if p_urgent then
    v_reason := nullif(trim(regexp_replace(coalesce(p_urgent_reason, E''), E'\\s+', E' ', E'g')), E'');
    if v_reason is null then raise exception E'\u0423\u043a\u0430\u0436\u0438\u0442\u0435, \u043f\u043e\u0447\u0435\u043c\u0443 \u044d\u0442\u043e \u0441\u0440\u043e\u0447\u043d\u043e'; end if;
    if length(v_reason) > 200 then raise exception E'\u041f\u0440\u0438\u0447\u0438\u043d\u0430 \u0441\u0440\u043e\u0447\u043d\u043e\u0441\u0442\u0438: \u0434\u043e 200 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
    perform public.assert_clean_text(v_reason, E'\u0412 \u043f\u0440\u0438\u0447\u0438\u043d\u0435 \u0441\u0440\u043e\u0447\u043d\u043e\u0441\u0442\u0438');
  end if;
  if coalesce(jsonb_array_length(p_photos), 0) < 1 then raise exception E'\u0414\u043e\u0431\u0430\u0432\u044c\u0442\u0435 \u0444\u043e\u0442\u043e (\u043c\u0438\u043d\u0438\u043c\u0443\u043c 1)'; end if;
  if jsonb_array_length(p_photos) > 3 then raise exception E'\u041d\u0435 \u0431\u043e\u043b\u044c\u0448\u0435 3 \u0444\u043e\u0442\u043e'; end if;
  v_folder := auth.uid()::text || E'/';
  for ph in select * from jsonb_array_elements(p_photos) loop
    if coalesce(ph ->> E'path', E'') !~ E'^[0-9a-f-]{36}/[0-9a-f-]{36}\\.jpg$'
       or coalesce(ph ->> E'thumb_path', E'') !~ E'^[0-9a-f-]{36}/[0-9a-f-]{36}_t\\.jpg$'
       or left(ph ->> E'path', length(v_folder)) <> v_folder
       or left(ph ->> E'thumb_path', length(v_folder)) <> v_folder then
      raise exception E'\u0424\u043e\u0442\u043e \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u043e' using errcode = E'42501';
    end if;
    if v_has_storage then
      execute E'select exists (select 1 from storage.objects where bucket_id = ''work-photos'' and name = $1)'
        into v_found using ph ->> E'path';
      if not v_found then raise exception E'\u0424\u043e\u0442\u043e \u0435\u0449\u0451 \u043d\u0435 \u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d\u043e, \u043d\u0430\u0436\u043c\u0438\u0442\u0435 \u00ab\u041f\u043e\u0432\u0442\u043e\u0440\u0438\u0442\u044c\u00bb'; end if;
    end if;
  end loop;
  if jsonb_array_length(p_files) > 5 then raise exception E'\u041d\u0435 \u0431\u043e\u043b\u044c\u0448\u0435 5 \u0444\u0430\u0439\u043b\u043e\u0432'; end if;
  for f in select * from jsonb_array_elements(p_files) loop
    if coalesce(f ->> E'path', E'') !~ E'^[0-9a-f-]{36}/[0-9a-f-]{36}\\.[a-z0-9]{1,8}$'
       or left(f ->> E'path', length(v_folder)) <> v_folder then
      raise exception E'\u0424\u0430\u0439\u043b \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d' using errcode = E'42501';
    end if;
    if v_has_storage then
      execute E'select exists (select 1 from storage.objects where bucket_id = ''work-photos'' and name = $1)'
        into v_found using f ->> E'path';
      if not v_found then raise exception E'\u0424\u0430\u0439\u043b \u0435\u0449\u0451 \u043d\u0435 \u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d, \u043d\u0430\u0436\u043c\u0438\u0442\u0435 \u00ab\u041f\u043e\u0432\u0442\u043e\u0440\u0438\u0442\u044c\u00bb'; end if;
    end if;
  end loop;
  select coalesce(store_id, public.default_store_id()) into v_store from employees where id = me;
  v_number := public.next_request_number(v_store);
  insert into requests (number, source, store_id, operation, subject, description, registered_at, created_by,
                        status, priority, due_at, department_id, place, materials, urgent_reason, last_activity_at)
  values (v_number, E'initiator', v_store, v_cat, v_desc, null,
          (now() at time zone public.app_timezone()), me, E'waiting',
          case when p_urgent then 1 else 3 end,
          p_due::timestamp, v_dept, v_place, v_mat, case when p_urgent then v_reason end, now())
  returning id into v_id;
  v_n := 0;
  for ph in select * from jsonb_array_elements(p_photos) loop
    v_n := v_n + 1;
    insert into extra_photos (owner_kind, owner_id, position, path, thumb_path, width, height, size_bytes, uploaded_by)
    values (E'request', v_id, v_n, ph ->> E'path', ph ->> E'thumb_path',
            nullif(ph ->> E'width', E'')::int, nullif(ph ->> E'height', E'')::int, nullif(ph ->> E'size_bytes', E'')::int, me)
    on conflict (path) do nothing;
    delete from photo_trash where path in (ph ->> E'path', ph ->> E'thumb_path');
  end loop;
  v_n := 0;
  for f in select * from jsonb_array_elements(p_files) loop
    v_n := v_n + 1;
    insert into request_files (request_id, position, path, name, size_bytes, uploaded_by)
    values (v_id, v_n, f ->> E'path', coalesce(nullif(f ->> E'name', E''), E'\u0434\u043e\u043a\u0443\u043c\u0435\u043d\u0442'),
            nullif(f ->> E'size_bytes', E'')::bigint, me)
    on conflict (path) do nothing;
  end loop;
  insert into request_events (request_id, kind, author_id, to_status, comment)
  values (v_id, E'create', me, E'waiting', E'\u0417\u0430\u044f\u0432\u043a\u0430 \u2116 ' || v_number);
  return jsonb_build_object(E'id', v_id, E'number', v_number);
end $function$;

-- Уникальность номера внутри магазина (была глобальная на number)
ALTER TABLE public.requests DROP CONSTRAINT IF EXISTS requests_number_key;
CREATE UNIQUE INDEX requests_number_key ON public.requests USING btree (store_id, number);
CREATE INDEX IF NOT EXISTS requests_store_idx ON public.requests USING btree (store_id);
