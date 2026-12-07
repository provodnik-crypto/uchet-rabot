-- Миграция 44 (этап 2, перед заливкой): поиск заявок по номеру — только свой магазин.
-- Номера уникальны в пределах магазина (миграция 35); функции, ищущие заявку по номеру,
-- обязаны фильтровать по current_store_id(), иначе находят чужую (найдено живым e2e-тестом:
-- смена мастера магазина 2 по заявке «1» находила закрытую заявку № 1 Тюмени).
-- submit_shift, submit_shift_core, attach_request_photos, request_card, requests_time,
-- requests_with_photos, set_request_phones, assert_request_store (поиск номера в стороже).
-- Откат: supabase/rollback/20261207000011_number_store_down.sql

CREATE OR REPLACE FUNCTION public.submit_shift(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_num text;
  v_req bigint;
  v_uuid uuid := nullif(payload ->> 'client_uuid', '')::uuid;
begin
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if not public.is_manager() and not public.legacy_shift_allowed() then
    if exists (select 1 from jsonb_array_elements(coalesce(payload -> 'entries', '[]')) x where nullif(trim(x ->> 'request_number'), '') is null) then
      raise exception 'Работы без заявки больше не вносятся — внесите их в карточке своей заявки';
    end if;
    -- «день» мастера и смены с уже отправленными/принятыми работами переписывать нельзя
    if v_uuid is not null and exists (
      select 1 from shifts s where s.client_uuid = v_uuid and s.author_id = me
        and (s.client_uuid = public.day_shift_uuid(me, s.work_date)
             or exists (select 1 from work_entries w join requests r on r.id = w.request_id
                        where w.shift_id = s.id and r.status <> 'in_work'))) then
      raise exception 'Эту смену уже нельзя изменить — работы вносятся в карточке заявки';
    end if;
  end if;
  if not public.is_manager() then
    for v_num in
      select distinct upper(trim(x ->> 'request_number'))
      from jsonb_array_elements(coalesce(payload -> 'entries', '[]')) x
      where nullif(trim(x ->> 'request_number'), '') is not null
    loop
      if not public.valid_request_number(v_num) then raise exception 'Номер заявки % в неверном формате', v_num; end if;
      select id into v_req from requests where number = v_num
        and (public.current_store_id() is null or store_id = public.current_store_id());
      if v_req is null then raise exception 'Заявка % не найдена. Номер вводить не нужно — сообщите МВСО', v_num; end if;
      perform public.claim_request_for_work(v_req, me);
    end loop;
  end if;
  return public.submit_shift_core(payload);
end $function$;

CREATE OR REPLACE FUNCTION public.submit_shift_core(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me          bigint := public.current_employee_id();
  v_uuid      uuid;
  v_date      date;
  v_shift     shifts%rowtype;
  v_entry     jsonb;
  v_pos       int := 0;
  v_req_num   text;
  v_req_id    bigint;
  v_item      price_items%rowtype;
  v_unit      units%rowtype;
  v_qty       numeric;
  v_price     bigint;
  v_entry_id  bigint;
  v_perf      bigint[];
  v_emp       bigint;
  v_pending   int := 0;
  i           int;
begin
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  begin
    v_uuid := (payload ->> 'client_uuid')::uuid;
    v_date := (payload ->> 'work_date')::date;
  exception when others then
    raise exception 'Неверные данные смены';
  end;
  if v_uuid is null or v_date is null then raise exception 'Неверные данные смены'; end if;
  if jsonb_typeof(coalesce(payload -> 'entries', '[]')) <> 'array' then raise exception 'Неверные данные смены'; end if;
  -- смена без новых работ допустима, если мастер отметил время по заявке (продолжал перенесённую)
  if jsonb_array_length(coalesce(payload -> 'entries', '[]')) = 0 and not public.payload_has_time(payload -> 'requests') then
    raise exception 'В смене нет ни одной работы';
  end if;
  if jsonb_array_length(coalesce(payload -> 'entries', '[]')) > 100 then raise exception 'Слишком много работ в одной смене'; end if;

  select * into v_shift from shifts where client_uuid = v_uuid for update;
  if found then
    if v_shift.author_id <> me then raise exception 'Нет доступа' using errcode = '42501'; end if;
    if (v_shift.submitted_at at time zone public.app_timezone())::date <> public.app_today() and not public.is_manager() then
      raise exception 'Смену можно изменить только в день отправки. Обратитесь к МВСО.';
    end if;
    if exists (select 1 from work_entries e left join entry_money m on m.entry_id = e.id
               where e.shift_id = v_shift.id and (e.status = 'rejected' or m.price_source = 'manual')) then
      raise exception 'МВСО уже обработал работы этой смены, изменить её нельзя.';
    end if;
  end if;

  if not public.is_manager() and v_date not in (public.app_today(), public.app_today() - 1) then
    raise exception 'Дата смены — сегодня или вчера';
  end if;

  if v_shift.id is null then
    insert into shifts (work_date, author_id, client_uuid) values (v_date, me, v_uuid) returning * into v_shift;
  else
    delete from work_entries where shift_id = v_shift.id;
    update shifts set work_date = v_date, updated_at = now() where id = v_shift.id;
  end if;

  for v_entry in select * from jsonb_array_elements(coalesce(payload -> 'entries', '[]')) loop
    v_pos := v_pos + 1;

    -- заявка: справочник пополняется номерами, которые вводят мастера
    v_req_id := null;
    v_req_num := upper(nullif(trim(v_entry ->> 'request_number'), ''));
    if v_req_num is not null then
      if not public.valid_request_number(v_req_num) then
        raise exception 'Работа %: номер заявки % в неверном формате', v_pos, v_req_num;
      end if;
      insert into requests (number, created_by) values (v_req_num, me) on conflict (number) do nothing;
      select id into v_req_id from requests where number = v_req_num
        and (public.current_store_id() is null or store_id = public.current_store_id());
    end if;

    if not exists (select 1 from departments where id = (v_entry ->> 'department_id')::smallint and is_active) then
      raise exception 'Работа %: выберите отдел', v_pos;
    end if;

    begin
      v_qty := (v_entry ->> 'quantity')::numeric;
    exception when others then
      raise exception 'Работа %: объём должен быть числом', v_pos;
    end;
    if v_qty is null or v_qty <= 0 then raise exception 'Работа %: объём должен быть больше нуля', v_pos; end if;
    if v_qty <> round(v_qty, 3) then raise exception 'Работа %: не больше трёх знаков после запятой', v_pos; end if;

    if v_entry ? 'price_item_id' and v_entry ->> 'price_item_id' is not null then
      select * into v_item from price_items
      where id = (v_entry ->> 'price_item_id')::bigint and is_active and not is_material;
      if not found then raise exception 'Работа %: позиция прайса не найдена или выключена', v_pos; end if;
      select * into v_unit from units where id = v_item.unit_id;
      v_price := public.price_on(v_item.id, v_date);
      if v_price is null then raise exception 'Работа %: у позиции «%» нет цены на эту дату', v_pos, v_item.short_name; end if;
    else
      v_item := null;
      if length(trim(coalesce(v_entry ->> 'custom_name', ''))) < 3 then
        raise exception 'Работа %: введите название работы (не короче 3 букв)', v_pos;
      end if;
      select * into v_unit from units where id = (v_entry ->> 'unit_id')::smallint;
      if not found then raise exception 'Работа %: выберите единицу измерения', v_pos; end if;
      v_price := null;
    end if;
    if v_unit.integer_only and v_qty <> trunc(v_qty) then
      raise exception 'Работа %: для «%» объём должен быть целым числом', v_pos, v_unit.code;
    end if;

    -- исполнители: без повторов, только активные мастера
    select array_agg(distinct x::bigint) into v_perf
    from jsonb_array_elements_text(coalesce(v_entry -> 'performer_ids', '[]'::jsonb)) x;
    if v_perf is null or cardinality(v_perf) = 0 then raise exception 'Работа %: выберите исполнителя', v_pos; end if;
    if (select count(*) from employees where id = any (v_perf) and is_active and role in ('master', 'manager')) <> cardinality(v_perf) then
      raise exception 'Работа %: исполнитель не найден или отключён', v_pos;
    end if;

    insert into work_entries (shift_id, position, request_id, department_id, price_item_id, custom_name, unit_id, quantity, note, status)
    values (
      v_shift.id, v_pos, v_req_id, (v_entry ->> 'department_id')::smallint, v_item.id,
      case when v_item.id is null then trim(v_entry ->> 'custom_name') end,
      v_unit.id, v_qty, nullif(trim(v_entry ->> 'note'), ''),
      case when v_item.id is null then 'pending' else 'priced' end
    ) returning id into v_entry_id;

    -- порядок исполнителей как в запросе: первый получает остаток копеек
    i := 0;
    for v_emp in
      select x::bigint from jsonb_array_elements_text(v_entry -> 'performer_ids') with ordinality as t(x, n)
      group by x order by min(n)
    loop
      i := i + 1;
      insert into entry_performers (entry_id, employee_id, position, share)
      values (v_entry_id, v_emp, i, round(1.0 / cardinality(v_perf), 6));
    end loop;

    -- фото работы (до 3): файлы уже загружены приложением в хранилище
    perform public.attach_entry_photos(v_entry_id, v_entry -> 'photos', v_pos);

    if v_item.id is not null then
      insert into entry_money (entry_id, unit_price_kop, total_kop, price_source)
      values (v_entry_id, v_price, round(v_qty * v_price)::bigint, 'price_list');
      perform public.recompute_performer_money(v_entry_id);
    else
      v_pending := v_pending + 1;
    end if;
  end loop;

  -- время и статус по заявкам (старые версии приложения их не присылают — тогда не трогаем)
  perform public.save_shift_requests(v_shift.id, payload -> 'requests');

  return jsonb_build_object('shift_id', v_shift.id, 'entries', v_pos, 'pending', v_pending);
end $function$;

CREATE OR REPLACE FUNCTION public.attach_request_photos(p_number text, p_photos jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_id bigint;
begin
  perform public.assert_request_store(null, p_number);
  perform public.require_manager();
  select id into v_id from requests where number = p_number
    and (public.current_store_id() is null or store_id = public.current_store_id()) for update;
  if v_id is null then raise exception 'Заявка % не найдена', p_number; end if;
  if exists (select 1 from extra_photos where owner_kind = 'request' and owner_id = v_id) then return 0; end if;
  perform public.attach_extra_photos('request', v_id, coalesce(p_photos, '[]'::jsonb), 1);
  return (select count(*) from extra_photos where owner_kind = 'request' and owner_id = v_id);
end $function$;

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

CREATE OR REPLACE FUNCTION public.requests_time(p_numbers text[], p_exclude uuid DEFAULT NULL::uuid)
 RETURNS TABLE(number text, plan_minutes integer, spent_minutes integer, since date, state text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select r.number, r.plan_minutes,
         coalesce(sum(sr.minutes) filter (where s.client_uuid is distinct from p_exclude), 0)::int,
         min(s.work_date) filter (where s.client_uuid is distinct from p_exclude),
         r.state
  from requests r
  left join shift_requests sr on sr.request_id = r.id
  left join shifts s on s.id = sr.shift_id
  where public.current_employee_id() is not null and r.number = any (p_numbers)
    and (public.current_store_id() is null or r.store_id = public.current_store_id())
  group by r.id
$function$;

CREATE OR REPLACE FUNCTION public.requests_with_photos(p_numbers text[])
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return coalesce((select array_agg(r.number) from requests r
    where r.number = any (p_numbers) and (public.current_store_id() is null or r.store_id = public.current_store_id())
      and exists (select 1 from extra_photos x where x.owner_kind = 'request' and x.owner_id = r.id)), '{}');
end $function$;

CREATE OR REPLACE FUNCTION public.set_request_phones(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  perform public.require_manager();
  if jsonb_typeof(p) is distinct from 'array' then return 0; end if;
  update requests r set contact_phone = x ->> 'phone'
  from jsonb_array_elements(p) x
  where r.number = x ->> 'number' and r.source = 'itsm' and r.contact_phone is null
    and (public.current_store_id() is null or store_id = public.current_store_id())
    and coalesce(x ->> 'phone', '') ~ '^031\d{3}(, 031\d{3}){0,2}$';
  get diagnostics n = row_count;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.assert_request_store(p_request bigint, p_number text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_id bigint := p_request;
  v_store smallint := public.current_store_id();
begin
  if v_store is null then return; end if; -- пользователь без магазина (офис) — без ограничений
  if v_id is null and p_number is not null then
    select id into v_id from requests where number = p_number
      and (public.current_store_id() is null or store_id = public.current_store_id());
  end if;
  if v_id is not null and exists (select 1 from requests r where r.id = v_id and r.store_id <> v_store) then
    raise exception E'\u0417\u0430\u044f\u0432\u043a\u0430 \u0438\u0437 \u0434\u0440\u0443\u0433\u043e\u0433\u043e \u043c\u0430\u0433\u0430\u0437\u0438\u043d\u0430' using errcode = '42501';
  end if;
end
$function$;
