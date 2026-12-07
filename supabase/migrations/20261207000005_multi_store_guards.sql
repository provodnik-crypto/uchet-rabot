-- Миграция 38 (этап 1): сторожа магазина для операций по ID.
-- assert_request_store / assert_entry_store — запрещают действия с заявкой/работой другого магазина.
-- Сторож добавлен первой строкой во все by-id операции (заявки, работы, комментарии);
-- can_see_entry теперь учитывает магазин (RLS работ и фото изолируется автоматически).
-- Откат: supabase/rollback/20261207000005_multi_store_guards_down.sql

CREATE OR REPLACE FUNCTION public.assert_request_store(p_request bigint, p_number text DEFAULT NULL)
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
    select id into v_id from requests where number = p_number;
  end if;
  if v_id is not null and exists (select 1 from requests r where r.id = v_id and r.store_id <> v_store) then
    raise exception E'\u0417\u0430\u044f\u0432\u043a\u0430 \u0438\u0437 \u0434\u0440\u0443\u0433\u043e\u0433\u043e \u043c\u0430\u0433\u0430\u0437\u0438\u043d\u0430' using errcode = '42501';
  end if;
end
$function$;

CREATE OR REPLACE FUNCTION public.assert_entry_store(p_entry bigint)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_store smallint := public.current_store_id();
begin
  if v_store is null then return; end if;
  if exists (
    select 1 from work_entries e
    join shifts s on s.id = e.shift_id
    join employees au on au.id = s.author_id
    where e.id = p_entry and au.store_id <> v_store
  ) then
    raise exception E'\u0420\u0430\u0431\u043e\u0442\u0430 \u0438\u0437 \u0434\u0440\u0443\u0433\u043e\u0433\u043e \u043c\u0430\u0433\u0430\u0437\u0438\u043d\u0430' using errcode = '42501';
  end if;
end
$function$;;

CREATE OR REPLACE FUNCTION public.accept_request(p_id bigint, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  update requests set status = 'accepted' where id = p_id and status = 'review';
  if not found then raise exception 'Принять можно только заявку «На проверке»'; end if;
  -- работы с ценой идут в суммы; вне прайса — после назначения цены
  update work_entries set status = 'priced' where request_id = p_id and status = 'awaiting';
  perform public.log_request_event(p_id, 'accept', 'review', 'accepted', p_comment);
end $function$;

CREATE OR REPLACE FUNCTION public.add_request_comment(p_id bigint, p_text text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id();
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа'; end if;
  if length(trim(coalesce(p_text, ''))) = 0 then raise exception 'Напишите сообщение'; end if;
  if length(trim(p_text)) > 1000 then raise exception 'Сообщение длиннее 1000 знаков'; end if;
  if not exists (select 1 from requests where id = p_id) then raise exception 'Заявка не найдена'; end if;
  perform public.log_request_event(p_id, 'comment', null, null, p_text);
  perform public.mark_request_read(p_id);
end $function$;

CREATE OR REPLACE FUNCTION public.add_request_photos(p_id bigint, p_photos jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  r requests;
  n int;
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  select * into r from requests where id = p_id for update;
  if not found then raise exception 'Заявка не найдена'; end if;
  if not public.is_manager() and not (r.responsible_id = me and r.status = 'in_work' and r.is_open) then
    raise exception 'Добавить фото может МВСО или мастер, у которого заявка в работе' using errcode = '42501';
  end if;
  select count(*) into n from extra_photos where owner_kind = 'request' and owner_id = p_id;
  if n + (case when jsonb_typeof(p_photos) = 'array' then jsonb_array_length(p_photos) else 0 end) > 12 then
    raise exception 'У заявки не больше 12 фото — удалите лишние';
  end if;
  perform public.attach_extra_photos('request', p_id, coalesce(p_photos, '[]'::jsonb), 1);
  update requests set last_activity_at = now() where id = p_id;
  return (select count(*) from extra_photos where owner_kind = 'request' and owner_id = p_id);
end $function$;

CREATE OR REPLACE FUNCTION public.add_request_work(p_request bigint, p_entry jsonb, p_replace bigint DEFAULT NULL::bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  r requests;
  s shifts;
  old work_entries;
  v_id bigint;
  v_key uuid;
begin
  perform public.assert_request_store(p_request);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  -- повтор того же нажатия (ответ не дошёл) — вернуть уже сохранённую работу
  if nullif(p_entry ->> 'client_key', '') is not null then
    v_key := (p_entry ->> 'client_key')::uuid;
    select w.id into v_id from work_entries w join shifts sh on sh.id = w.shift_id where w.client_key = v_key and sh.author_id = me;
    if v_id is not null then return v_id; end if;
  end if;
  select * into r from requests where id = p_request for update;
  if r.id is null then raise exception 'Заявка не найдена'; end if;
  if r.status <> 'in_work' or r.responsible_id is distinct from me or not r.is_open then
    raise exception 'Работы вносит мастер, у которого заявка «В работе»';
  end if;
  if p_replace is not null then
    old := public.my_editable_entry(p_replace);
    if old.id is null or old.request_id <> p_request then raise exception 'Эту работу уже нельзя изменить'; end if;
    select * into s from shifts where id = old.shift_id for update;
    delete from work_entries where id = old.id;   -- фото уходят в корзину триггером; новые снова привяжутся
  else
    s := public.day_shift(me, public.app_today());
  end if;
  v_id := public.insert_work_entry(s, p_request, p_entry);
  if v_key is not null then update work_entries set client_key = v_key where id = v_id; end if;
  update requests set last_activity_at = now() where id = p_request;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.add_request_files(p_request bigint, p_files jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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
  perform public.assert_request_store(p_request);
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

CREATE OR REPLACE FUNCTION public.assign_request(p_id bigint, p_employee_id bigint, p_contractor boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r requests;
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  if p_employee_id is not null and not exists (
    select 1 from employees where id = p_employee_id and is_active and role in ('master', 'manager')
  ) then raise exception 'Сотрудник не найден'; end if;
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception 'Заявка не найдена'; end if;
  if coalesce(p_contractor, false) then
    if r.status in ('review', 'accepted') then raise exception 'Заявка уже отправлена на проверку'; end if;
    update requests set assignee_id = null, to_contractor = true, status = 'contractor', responsible_id = null, taken_at = null,
                        hold_reason = null, hold_for = null, paused_at = null, pause_request = null, pause_requested_at = null
    where id = p_id;
    delete from request_members where request_id = p_id;
    perform public.log_request_event(p_id, 'contractor', r.status, 'contractor');
    if r.status = 'in_work' then perform public.resume_next(r.responsible_id); end if;
  else
    update requests set assignee_id = p_employee_id, to_contractor = false,
                        status = case when r.status = 'contractor' then 'waiting' else r.status end
    where id = p_id;
    perform public.log_request_event(p_id, 'assign', r.status, case when r.status = 'contractor' then 'waiting' else r.status end,
      coalesce('Назначена: ' || (select display_name from employees where id = p_employee_id), 'Назначение снято'));
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.cancel_request(p_id bigint, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r requests;
  v_resp bigint;
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u0430'; end if;
  if not r.is_open then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430 \u0443\u0436\u0435 \u0437\u0430\u043A\u0440\u044B\u0442\u0430'; end if;
  if r.status = 'accepted' then
    raise exception E'\u041F\u0440\u0438\u043D\u044F\u0442\u0443\u044E \u0437\u0430\u044F\u0432\u043A\u0443 \u043E\u0442\u043C\u0435\u043D\u0438\u0442\u044C \u043D\u0435\u043B\u044C\u0437\u044F \u2014 \u0440\u0430\u0431\u043E\u0442\u044B \u0443\u0436\u0435 \u0437\u0430\u0441\u0447\u0438\u0442\u0430\u043D\u044B \u043C\u0430\u0441\u0442\u0435\u0440\u0430\u043C';
  end if;
  if coalesce(trim(p_comment), '') = '' then
    raise exception E'\u0423\u043A\u0430\u0436\u0438\u0442\u0435 \u043F\u0440\u0438\u0447\u0438\u043D\u0443 \u043E\u0442\u043C\u0435\u043D\u044B';
  end if;
  v_resp := r.responsible_id;
  update requests set status = 'cancelled', is_open = false, closed_at = now(), closed_by = public.current_employee_id(),
                      responsible_id = null, taken_at = null, returned_comment = null, hold_reason = null, hold_for = null,
                      paused_at = null, pause_request = null, pause_requested_at = null, last_activity_at = now()
  where id = p_id;
  delete from request_members where request_id = p_id;
  update work_entries set status = 'rejected', reject_comment = E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043E\u0442\u043C\u0435\u043D\u0435\u043D\u0430'
    where request_id = p_id and status in ('awaiting', 'pending');
  if r.status = 'in_work' then perform public.resume_next(v_resp); end if;
  perform public.log_request_event(p_id, 'cancel', r.status, 'cancelled', trim(p_comment));
end $function$;

CREATE OR REPLACE FUNCTION public.cancel_initiator_request(p_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_initiator_id();
  r requests;
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430' using errcode = '42501'; end if;
  select * into r from requests where id = p_id for update;
  if not found then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u0430'; end if;
  if r.created_by <> me then raise exception E'\u041E\u0442\u043C\u0435\u043D\u0438\u0442\u044C \u043C\u043E\u0436\u043D\u043E \u0442\u043E\u043B\u044C\u043A\u043E \u0441\u0432\u043E\u044E \u0437\u0430\u044F\u0432\u043A\u0443' using errcode = '42501'; end if;
  if not (r.is_open and r.status = 'waiting') then
    raise exception E'\u0417\u0430\u044F\u0432\u043A\u0443 \u0443\u0436\u0435 \u0432\u0437\u044F\u043B\u0438 \u0432 \u0440\u0430\u0431\u043E\u0442\u0443 \u2014 \u043E\u0431 \u043E\u0442\u043C\u0435\u043D\u0435 \u043F\u043E\u043F\u0440\u043E\u0441\u0438\u0442\u0435 \u041C\u0412\u0421\u041E';
  end if;
  update requests set status = 'cancelled', is_open = false, closed_at = now(), closed_by = me, last_activity_at = now() where id = r.id;
  insert into request_events (request_id, kind, author_id, comment)
  values (r.id, 'cancel', me, E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043E\u0442\u043C\u0435\u043D\u0435\u043D\u0430 \u0441\u043E\u0437\u0434\u0430\u0442\u0435\u043B\u0435\u043C');
end $function$;

CREATE OR REPLACE FUNCTION public.cant_do(p_id bigint, p_reason text, p_comment text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id(); r requests; c text := left(trim(coalesce(p_comment, '')), 900);
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if length(c) < 3 then raise exception 'Напишите, почему не можете выполнить'; end if;
  select * into r from requests where id = p_id for update;
  if r.id is null or r.status <> 'in_work' or r.responsible_id is distinct from me or not r.is_open then
    raise exception 'Можно только по своей заявке в работе';
  end if;
  if p_reason = 'materials' then
    update requests set status = 'paused', hold_reason = 'materials', hold_for = null, paused_at = now(),
                        pause_request = null, pause_requested_at = null
    where id = p_id;
    perform public.log_request_event(p_id, 'pause', 'in_work', 'paused', 'Нет материалов: ' || c);
    perform public.resume_next(me);
  elsif p_reason = 'not_needed' then
    if exists (select 1 from master_reports where about_request = p_id and kind = 'close' and status in ('new', 'read')) then
      raise exception 'Просьба уже у МВСО — дождитесь ответа';
    end if;
    insert into master_reports (author_id, text, about_request, kind) values (me, c, p_id, 'close');
    perform public.log_request_event(p_id, 'comment', null, null, 'Прошу закрыть заявку — не нужна: ' || c);
  elsif p_reason = 'contractor' then
    perform public.request_contractor(p_id, c);
  else
    raise exception 'Неизвестная причина';
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.decide_pause(p_id bigint, p_approve boolean, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r requests;
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  select * into r from requests where id = p_id for update;
  if r.id is null or r.pause_request is null or r.status <> 'in_work' then raise exception 'Запроса на приостановку нет'; end if;
  if p_approve then
    update requests set status = 'paused', hold_reason = 'pause', paused_at = now(), pause_request = null, pause_requested_at = null
    where id = p_id;
    perform public.log_request_event(p_id, 'pause', 'in_work', 'paused', coalesce(nullif(trim(p_comment), ''), r.pause_request));
    perform public.resume_next(r.responsible_id);
  else
    if length(trim(coalesce(p_comment, ''))) < 3 then raise exception 'Напишите, почему нельзя приостановить'; end if;
    update requests set pause_request = null, pause_requested_at = null where id = p_id;
    perform public.log_request_event(p_id, 'pause_reject', 'in_work', 'in_work', p_comment);
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.refuse_request(p_id bigint, p_comment text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id(); v_shifts bigint[]; n integer;
begin
  perform public.assert_request_store(p_id);
  if length(trim(coalesce(p_comment, ''))) < 3 then raise exception 'Напишите, почему отказываетесь'; end if;
  update requests set status = 'waiting', responsible_id = null, taken_at = null, returned_comment = null,
                      pause_request = null, pause_requested_at = null
  where id = p_id and status = 'in_work' and responsible_id = me and is_open;
  if not found then raise exception 'Отказаться может только мастер, который взял заявку'; end if;
  -- несданные работы по заявке удаляются: следующий мастер начинает с чистой заявки
  select array_agg(distinct shift_id) into v_shifts from work_entries where request_id = p_id and status in ('awaiting', 'pending');
  delete from work_entries where request_id = p_id and status in ('awaiting', 'pending');
  get diagnostics n = row_count;
  delete from shifts x where x.id = any (coalesce(v_shifts, '{}')) and not exists (select 1 from work_entries where shift_id = x.id)
    and not exists (select 1 from shift_requests where shift_id = x.id);
  delete from request_members where request_id = p_id;
  perform public.log_request_event(p_id, 'refuse', 'in_work', 'waiting',
    p_comment || case when n > 0 then ' (удалено работ: ' || n || ')' else '' end);
  perform public.resume_next(me);
end $function$;

CREATE OR REPLACE FUNCTION public.request_contractor(p_id bigint, p_reason text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id(); r requests; v_id bigint;
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Напишите, почему нужен подрядчик'; end if;
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception 'Заявка не найдена'; end if;
  if r.status not in ('in_work', 'paused') or (r.responsible_id is distinct from me
     and not exists (select 1 from request_members m where m.request_id = p_id and m.employee_id = me)) then
    raise exception 'Попросить можно только по своей заявке в работе';
  end if;
  if exists (select 1 from master_reports where about_request = p_id and kind = 'contractor' and status in ('new', 'read')) then
    raise exception 'Просьба уже у МВСО — дождитесь ответа';
  end if;
  insert into master_reports (author_id, text, about_request, kind) values (me, left(trim(p_reason), 1000), p_id, 'contractor') returning id into v_id;
  perform public.log_request_event(p_id, 'comment', null, null, 'Прошу передать подрядчику: ' || left(trim(p_reason), 900));
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.request_extra_fields(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.assert_request_store(p_id);
  if public.current_employee_id() is null then raise exception 'Нет доступа'; end if;
  return (
    select jsonb_build_object(
      'id', r.id,
      'place', r.place, 'materials', r.materials, 'urgent_reason', r.urgent_reason, 'safety', r.safety,
      'due_at', r.due_at,
      'department_name', d.name,
      'creator_name', cr.display_name)
    from requests r
    left join departments d on d.id = r.department_id
    left join employees cr on cr.id = r.created_by
    where r.id = p_id);
end $function$;

CREATE OR REPLACE FUNCTION public.request_extras(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_manager boolean := public.is_manager();
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  return (select jsonb_build_object(
      'contact_phone', r.contact_phone,
      'can_add', v_manager or (r.responsible_id = me and r.status = 'in_work' and r.is_open),
      'photos', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'path', x.path, 'thumb_path', x.thumb_path,
                                                              'can_delete', v_manager or x.uploaded_by = me) order by x.position)
                          from extra_photos x where x.owner_kind = 'request' and x.owner_id = r.id), '[]'::jsonb))
    from requests r where r.id = p_id);
end $function$;

CREATE OR REPLACE FUNCTION public.request_initiator_info(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.assert_request_store(p_id);
  if not public.is_manager() then raise exception 'Нет доступа' using errcode = '42501'; end if;
  return (
    select jsonb_build_object(
      'creator_name', cr.display_name, 'creator_grade', cr.grade,
      'creator_work_phone', cr.work_phone, 'creator_mobile', c.mobile,
      'department_name', d.name, 'place', r.place, 'materials', r.materials,
      'urgent_reason', r.urgent_reason,
      'rating_score', g.score, 'rating_comment', g.comment, 'rated_at', g.created_at)
    from requests r
    left join employees cr on cr.id = r.created_by
    left join initiator_contacts c on c.employee_id = cr.id
    left join departments d on d.id = r.department_id
    left join request_ratings g on g.request_id = r.id
    where r.id = p_id);
end $function$;

CREATE OR REPLACE FUNCTION public.request_money(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  return (
    select jsonb_build_object(
      'works', coalesce(jsonb_agg(jsonb_build_object(
        'id', w.id, 'unit_price_kop', m.unit_price_kop, 'total_kop', m.total_kop,
        'corrected_at', (select max(c.corrected_at) from entry_corrections c where c.entry_id = w.id)) order by w.id), '[]'::jsonb),
      -- итог: работы с ценой, кроме отклонённых
      'total_kop', coalesce(sum(m.total_kop) filter (where w.status <> 'rejected'), 0),
      'unpriced', count(*) filter (where m.entry_id is null and w.status <> 'rejected'))
    from work_entries w
    left join entry_money m on m.entry_id = w.id
    where w.request_id = p_id);
end $function$;

CREATE OR REPLACE FUNCTION public.request_pause(p_id bigint, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id();
begin
  perform public.assert_request_store(p_id);
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Напишите причину: чего ждёте'; end if;
  update requests set pause_request = left(trim(p_reason), 1000), pause_requested_at = now()
  where id = p_id and status = 'in_work' and responsible_id = me and is_open;
  if not found then raise exception 'Приостановить может только мастер, у которого заявка в работе'; end if;
  perform public.log_request_event(p_id, 'pause_request', 'in_work', 'in_work', p_reason);
end $function$;

CREATE OR REPLACE FUNCTION public.resume_request(p_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_manager boolean := public.is_manager();
  r requests;
begin
  perform public.assert_request_store(p_id);
  select * into r from requests where id = p_id for update;
  if r.id is null or r.status <> 'paused' or not r.is_open then raise exception 'Заявка не приостановлена'; end if;
  if not v_manager and r.responsible_id is distinct from me then raise exception 'Продолжить может мастер, у которого заявка'; end if;
  perform public.assert_free(r.responsible_id, p_id, not v_manager);
  update requests set status = 'in_work', hold_reason = null, hold_for = null, paused_at = null where id = p_id;
  perform public.log_request_event(p_id, 'resume', 'paused', 'in_work', null);
end $function$;

CREATE OR REPLACE FUNCTION public.return_request(p_id bigint, p_comment text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r requests;
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  if length(trim(coalesce(p_comment, ''))) < 3 then raise exception '\u041d\u0430\u043f\u0438\u0448\u0438\u0442\u0435, \u0447\u0442\u043e \u0438\u0441\u043f\u0440\u0430\u0432\u0438\u0442\u044c'; end if;
  select * into r from requests where id = p_id and status = 'review' for update;
  if r.id is null then raise exception '\u0412\u0435\u0440\u043d\u0443\u0442\u044c \u043c\u043e\u0436\u043d\u043e \u0442\u043e\u043b\u044c\u043a\u043e \u0437\u0430\u044f\u0432\u043a\u0443 \u00ab\u041d\u0430 \u043f\u0440\u043e\u0432\u0435\u0440\u043a\u0435\u00bb'; end if;
  perform 1 from employees where id = r.responsible_id for update;
  if r.is_open and public.active_request_count(r.responsible_id, p_id) >= public.max_active_requests() then
    update requests set status = 'paused', hold_reason = 'returned', paused_at = now(), returned_comment = trim(p_comment) where id = p_id;
    perform public.log_request_event(p_id, 'return', 'review', 'paused', p_comment);
  else
    update requests set status = 'in_work', returned_comment = trim(p_comment) where id = p_id;
    perform public.log_request_event(p_id, 'return', 'review', 'in_work', p_comment);
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.send_request_for_review(p_id bigint, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id();
begin
  perform public.assert_request_store(p_id);
  if not exists (select 1 from requests where id = p_id and status = 'in_work' and responsible_id = me and is_open) then
    raise exception 'Отправить может только мастер, который взял заявку';
  end if;
  if not public.legacy_shift_allowed()
     and not exists (select 1 from extra_photos x where x.owner_kind = 'result' and x.owner_id = p_id) then
    raise exception 'Добавьте фото результата';
  end if;
  if not exists (select 1 from work_entries where request_id = p_id and status <> 'rejected') then
    raise exception 'Добавьте хотя бы одну работу по заявке';
  end if;
  update requests set status = 'review', sent_at = now(), returned_comment = null, pause_request = null, pause_requested_at = null
  where id = p_id;
  perform public.log_request_event(p_id, 'send', 'in_work', 'review', p_comment);
  perform public.resume_next(me);
end $function$;

CREATE OR REPLACE FUNCTION public.send_request_for_review_photos(p_id bigint, p_comment text, p_photos jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id();
begin
  perform public.assert_request_store(p_id);
  if not exists (select 1 from requests where id = p_id and status = 'in_work' and responsible_id = me and is_open) then
    raise exception 'Отправить может только мастер, который взял заявку';
  end if;
  perform public.attach_extra_photos('result', p_id, coalesce(p_photos, '[]'::jsonb), 1);
  perform public.send_request_for_review(p_id, p_comment);
end $function$;

CREATE OR REPLACE FUNCTION public.set_manual_request_title(p_id bigint, p_title text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t text := trim(coalesce(p_title, ''));
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  if length(t) < 3 or length(t) > 200 then raise exception 'Название — от 3 до 200 знаков'; end if;
  update requests set operation = t, subject = t where id = p_id and source = 'manual';
  if not found then raise exception 'Менять название можно только у ручной заявки'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.set_request_open(p_id bigint, p_open boolean, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r requests;
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception '\u0417\u0430\u044f\u0432\u043a\u0430 \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u0430'; end if;
  if not p_open then
    if r.is_open then
      if r.status <> 'accepted' and coalesce(trim(p_comment), '') = '' then
        raise exception '\u0423\u043a\u0430\u0436\u0438\u0442\u0435 \u043f\u0440\u0438\u0447\u0438\u043d\u0443 \u0437\u0430\u043a\u0440\u044b\u0442\u0438\u044f';
      end if;
      perform public.close_request_core(p_id);
      if r.status <> 'accepted' then
        perform public.log_request_event(p_id, 'close', r.status, r.status, trim(p_comment));
      end if;
    end if;
    return;
  end if;
  if r.status = 'cancelled' then
    raise exception '\u041e\u0442\u043c\u0435\u043d\u0451\u043d\u043d\u0443\u044e \u0437\u0430\u044f\u0432\u043a\u0443 \u043e\u0442\u043a\u0440\u044b\u0442\u044c \u0441\u043d\u043e\u0432\u0430 \u043d\u0435\u043b\u044c\u0437\u044f';
  end if;
  if not r.is_open and r.status = 'in_work' then
    perform 1 from employees where id = r.responsible_id for update;
    if public.active_request_count(r.responsible_id, p_id) >= public.max_active_requests() then
      update requests set status = 'paused', hold_reason = 'pause', paused_at = now(), pause_request = null, pause_requested_at = null
      where id = p_id;
    end if;
  end if;
  update requests set is_open = true, closed_at = null, closed_by = null where id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.set_request_priority(p_id bigint, p_priority smallint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_old smallint;
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  if p_priority not between 1 and 4 then raise exception 'Неверный приоритет'; end if;
  select priority into v_old from requests where id = p_id;
  if not found then raise exception 'Заявка не найдена'; end if;
  if exists (select 1 from requests where id = p_id and (status = 'accepted' or not is_open)) then
    raise exception 'У принятой или закрытой заявки приоритет не меняется';
  end if;
  if v_old = p_priority then return; end if;
  update requests set priority = p_priority where id = p_id;
  perform public.log_request_event(p_id, 'priority', null, null,
    (array['Срочно', 'Высокий', 'Обычный', 'Низкий'])[p_priority]);
end $function$;

CREATE OR REPLACE FUNCTION public.set_request_responsible(p_id bigint, p_employee bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r requests;
  a requests;
  v_old bigint;
begin
  perform public.assert_request_store(p_id);
  perform public.require_manager();
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception '\u0417\u0430\u044f\u0432\u043a\u0430 \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u0430'; end if;
  if r.status in ('review', 'accepted') then raise exception '\u0417\u0430\u044f\u0432\u043a\u0430 \u0443\u0436\u0435 \u043e\u0442\u043f\u0440\u0430\u0432\u043b\u0435\u043d\u0430 \u043d\u0430 \u043f\u0440\u043e\u0432\u0435\u0440\u043a\u0443'; end if;
  v_old := case when r.status = 'in_work' and r.responsible_id is distinct from p_employee then r.responsible_id end;
  if p_employee is null then
    update requests set status = 'waiting', responsible_id = null, taken_at = null, to_contractor = false,
                        hold_reason = null, hold_for = null, paused_at = null, pause_request = null, pause_requested_at = null
    where id = p_id;
    delete from request_members where request_id = p_id;
    perform public.log_request_event(p_id, 'responsible', r.status, 'waiting', '\u0421\u043d\u044f\u0442\u0430 \u0441 \u043c\u0430\u0441\u0442\u0435\u0440\u0430');
  else
    if not exists (select 1 from employees where id = p_employee and is_active and role = 'master') then
      raise exception '\u041c\u0430\u0441\u0442\u0435\u0440 \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d';
    end if;
    perform 1 from employees where id = p_employee for update;
    if public.active_request_count(p_employee, p_id) >= public.max_active_requests() and r.is_open then
      if r.priority = 1 then
        update requests set status = 'paused', hold_reason = 'urgent', hold_for = p_id, paused_at = now(),
                            pause_request = null, pause_requested_at = null
        where id = a.id;
        perform public.log_request_event(a.id, 'pause', 'in_work', 'paused', '\u0418\u0437-\u0437\u0430 \u0441\u0440\u043e\u0447\u043d\u043e\u0439 ' || public.request_label(r.number));
      else
        a := public.active_request_of(p_employee, p_id);
        raise exception '\u0423 \u043c\u0430\u0441\u0442\u0435\u0440\u0430 \u0443\u0436\u0435 3 \u0437\u0430\u044f\u0432\u043a\u0438 \u0432 \u0440\u0430\u0431\u043e\u0442\u0435 \u2014 \u043d\u0430\u0437\u043d\u0430\u0447\u044c\u0442\u0435 \u043f\u043e\u0437\u0436\u0435 \u0438\u043b\u0438 \u043f\u043e\u0441\u0442\u0430\u0432\u044c\u0442\u0435 \u0437\u0430\u044f\u0432\u043a\u0435 \u00ab\u0421\u0440\u043e\u0447\u043d\u043e\u00bb';
      end if;
    end if;
    update requests set status = 'in_work', responsible_id = p_employee,
                        taken_at = coalesce(case when r.responsible_id = p_employee then r.taken_at end, now()),
                        to_contractor = false, assignee_id = p_employee,
                        hold_reason = null, hold_for = null, paused_at = null, pause_request = null, pause_requested_at = null
    where id = p_id;
    delete from request_members where request_id = p_id and employee_id = p_employee;
    perform public.log_request_event(p_id, 'responsible', r.status, 'in_work',
      '\u041e\u0442\u0432\u0435\u0442\u0441\u0442\u0432\u0435\u043d\u043d\u044b\u0439: ' || (select display_name from employees where id = p_employee));
  end if;
  perform public.resume_next(v_old);
end $function$;

CREATE OR REPLACE FUNCTION public.set_request_title(p_id bigint, p_title text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  t text := trim(regexp_replace(coalesce(p_title, ''), '\s+', ' ', 'g'));
  r requests;
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if t = '' then raise exception 'Название не может быть пустым'; end if;
  if length(t) > 200 then raise exception 'Слишком длинно: до 200 знаков'; end if;
  select * into r from requests where id = p_id for update;
  if not found then raise exception 'Заявка не найдена'; end if;
  if not public.can_edit_request_title(p_id) then
    raise exception 'Название меняет МВСО. Мастер — только у своей заявки, пока она не отправлена на проверку.' using errcode = '42501';
  end if;
  if r.operation is not distinct from t then return; end if;
  -- subject у ручной заявки — то же название; у ITSM — тема «для себя» руководителя, её не трогаем, если он её менял
  update requests set operation = t,
         subject = case when source = 'manual' or subject is null or subject is not distinct from r.operation then t else subject end,
         title_edited_by = me, title_edited_at = now()
  where id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.set_request_state(p_request bigint, p_done boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.assert_request_store(p_request);
  perform public.require_manager();
  if p_done then
    update requests set state = 'done', manager_closed_at = now() where id = p_request;
  else
    update requests set manager_closed_at = null where id = p_request;
    perform public.refresh_request_state(p_request);
    update requests set state = 'open' where id = p_request and state is distinct from 'open';
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.submit_initiator_rating(p_request_id bigint, p_score smallint, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_initiator_id();
  r requests;
  v_comment text;
begin
  perform public.assert_request_store(p_request_id);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  select * into r from requests where id = p_request_id;
  if not found then raise exception 'Заявка не найдена'; end if;
  if r.created_by <> me then raise exception 'Оценить можно только свою заявку' using errcode = '42501'; end if;
  if r.status <> 'accepted' then raise exception 'Оценить можно выполненную заявку'; end if;
  if exists (select 1 from request_ratings where request_id = r.id) then
    raise exception 'Эта заявка уже оценена';
  end if;
  if coalesce(p_score, 0) not between 1 and 5 then raise exception 'Поставьте оценку от 1 до 5'; end if;
  v_comment := nullif(trim(regexp_replace(coalesce(p_comment, ''), '\s+', ' ', 'g')), '');
  -- низкая оценка (1–3): без объяснения нельзя — руководителю важно знать, что пошло не так
  if p_score <= 3 and v_comment is null then raise exception 'Расскажите, что пошло не так'; end if;
  if length(coalesce(v_comment, '')) > 300 then raise exception 'Слишком длинно: до 300 знаков'; end if;
  perform public.assert_clean_text(v_comment, 'В комментарии');
  insert into request_ratings (request_id, employee_id, score, comment)
  values (r.id, me, p_score, v_comment);
end $function$;

CREATE OR REPLACE FUNCTION public.take_request(p_id bigint, p_plan_minutes integer, p_member_ids bigint[] DEFAULT '{}'::bigint[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  r requests;
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if p_plan_minutes is not null and (p_plan_minutes < 15 or p_plan_minutes > 100000) then
    raise exception 'Примерное время: от 15 минут';
  end if;
  -- сначала — почему эту заявку вообще нельзя взять, потом — свободен ли мастер
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception 'Заявка не найдена'; end if;
  if not r.is_open then raise exception 'Заявка закрыта'; end if;
  if r.status = 'contractor' or r.to_contractor then raise exception 'Заявка у подрядчика'; end if;
  if r.responsible_id = me then raise exception 'Заявка уже у вас в работе'; end if;
  if r.responsible_id is not null then
    raise exception 'Заявку уже взял %', (select display_name from employees where id = r.responsible_id);
  end if;
  if r.assignee_id is not null and r.assignee_id <> me then
    raise exception 'Заявка назначена: %', (select display_name from employees where id = r.assignee_id);
  end if;
  if r.status <> 'waiting' then raise exception 'Заявку сейчас нельзя взять'; end if;
  perform public.assert_free(me, p_id, true);
  update requests set status = 'in_work', responsible_id = me, taken_at = now(),
                      plan_minutes = coalesce(p_plan_minutes, plan_minutes), returned_comment = null
  where id = p_id;
  delete from request_members where request_id = p_id;
  insert into request_members (request_id, employee_id)
  select p_id, e.id from employees e
  where e.id = any (coalesce(p_member_ids, '{}')) and e.id <> me and e.is_active and e.role = 'master';
  perform public.log_request_event(p_id, 'take', 'waiting', 'in_work',
    case when p_plan_minutes is not null then 'Примерно: ' || public.minutes_label(p_plan_minutes) end);
end $function$;

CREATE OR REPLACE FUNCTION public.mark_request_read(p_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id();
begin
  perform public.assert_request_store(p_id);
  if me is null then raise exception 'Нет доступа'; end if;
  insert into request_reads (request_id, employee_id, read_at) values (p_id, me, clock_timestamp())
  on conflict (request_id, employee_id) do update set read_at = excluded.read_at;
end $function$;

CREATE OR REPLACE FUNCTION public.initiator_request_card(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_initiator_id();
begin
  perform public.assert_request_store(p_id);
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
  select id into v_id from requests where number = p_number for update;
  if v_id is null then raise exception 'Заявка % не найдена', p_number; end if;
  if exists (select 1 from extra_photos where owner_kind = 'request' and owner_id = v_id) then return 0; end if;
  perform public.attach_extra_photos('request', v_id, coalesce(p_photos, '[]'::jsonb), 1);
  return (select count(*) from extra_photos where owner_kind = 'request' and owner_id = v_id);
end $function$;

CREATE OR REPLACE FUNCTION public.delete_request_comment(p_event bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id(); ev request_events;
begin
  perform public.assert_request_store((select request_id from request_events where id = p_event));
  if me is null then raise exception 'Нет доступа'; end if;
  select * into ev from request_events where id = p_event and kind = 'comment' for update;
  if ev.id is null or ev.deleted_at is not null then raise exception 'Сообщение не найдено'; end if;
  if ev.author_id is distinct from me and not public.is_manager() then
    raise exception 'Удалить чужое сообщение может только МВСО';
  end if;
  update request_events set comment = null, deleted_at = now(), deleted_by = me where id = p_event;
end $function$;

CREATE OR REPLACE FUNCTION public.edit_request_comment(p_event bigint, p_text text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_employee_id(); ev request_events;
begin
  perform public.assert_request_store((select request_id from request_events where id = p_event));
  if me is null then raise exception 'Нет доступа'; end if;
  if length(trim(coalesce(p_text, ''))) = 0 then raise exception 'Напишите сообщение'; end if;
  if length(trim(p_text)) > 1000 then raise exception 'Сообщение длиннее 1000 знаков'; end if;
  select * into ev from request_events where id = p_event and kind = 'comment' for update;
  if ev.id is null or ev.deleted_at is not null then raise exception 'Сообщение не найдено'; end if;
  if ev.author_id is distinct from me then raise exception 'Исправить можно только своё сообщение'; end if;
  if ev.comment is not distinct from trim(p_text) then return; end if;
  update request_events set comment = trim(p_text), edited_at = now() where id = p_event;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_correct_entry(p_entry bigint, p_quantity numeric, p_unit_price_kop bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e work_entries%rowtype;
  m entry_money%rowtype;
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  select * into e from work_entries where id = p_entry for update;
  if not found then raise exception 'Работа не найдена'; end if;
  if e.status = 'rejected' then raise exception 'Работа отклонена — исправлять нечего'; end if;
  select * into m from entry_money where entry_id = e.id for update;
  if not found then raise exception 'У работы ещё нет цены — оцените её в «На оценке»'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'Объём должен быть больше нуля'; end if;
  if p_quantity > 100000 then raise exception 'Слишком большой объём'; end if;
  if p_unit_price_kop is null or p_unit_price_kop <= 0 then raise exception 'Цена должна быть больше нуля'; end if;
  if p_unit_price_kop > 100000000 then raise exception 'Слишком большая цена'; end if;
  if p_quantity = e.quantity and p_unit_price_kop = m.unit_price_kop then return; end if;

  -- объём проверяет триггер check_entry_quantity (целое для «шт»)
  if p_quantity <> e.quantity then
    update work_entries set quantity = p_quantity where id = e.id;
  end if;
  update entry_money
     set unit_price_kop = p_unit_price_kop,
         total_kop = greatest(round(p_quantity * p_unit_price_kop), 1)::bigint,
         price_source = case when p_unit_price_kop <> m.unit_price_kop then 'manual' else price_source end
   where entry_id = e.id;
  perform public.recompute_performer_money(e.id);
  insert into entry_corrections (entry_id, old_quantity, new_quantity, old_unit_price_kop, new_unit_price_kop, corrected_by)
  values (e.id, e.quantity, p_quantity, m.unit_price_kop, p_unit_price_kop, public.current_employee_id());
end $function$;

CREATE OR REPLACE FUNCTION public.admin_delete_entry(p_entry bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_shift bigint;
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  delete from work_entries where id = p_entry returning shift_id into v_shift;
  if v_shift is null then raise exception 'Работа не найдена'; end if;
  delete from shifts s where s.id = v_shift and not exists (select 1 from work_entries where shift_id = v_shift);
end $function$;

CREATE OR REPLACE FUNCTION public.admin_set_entry_date(p_entry bigint, p_date date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare w work_entries; old_s shifts; new_s shifts;
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  if p_date is null or p_date > public.app_today() then raise exception 'Дата не может быть в будущем'; end if;
  select * into w from work_entries where id = p_entry for update;
  if w.id is null then raise exception 'Работа не найдена'; end if;
  select * into old_s from shifts where id = w.shift_id;
  if old_s.work_date = p_date then return; end if;
  new_s := public.day_shift(old_s.author_id, p_date);
  update work_entries set shift_id = new_s.id,
         position = coalesce((select max(position) from work_entries where shift_id = new_s.id), 0) + 1
  where id = p_entry;
  delete from shifts x where x.id = old_s.id and not exists (select 1 from work_entries where shift_id = old_s.id)
    and not exists (select 1 from shift_requests where shift_id = old_s.id);
end $function$;

CREATE OR REPLACE FUNCTION public.admin_update_entry(p_entry bigint, p_quantity numeric, p_department smallint, p_note text, p_performer_ids bigint[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e work_entries%rowtype;
  v_ids bigint[];
  i int := 0;
  v_emp bigint;
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  select * into e from work_entries where id = p_entry for update;
  if not found then raise exception 'Работа не найдена'; end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'Объём должен быть больше нуля'; end if;
  if not exists (select 1 from departments where id = p_department) then raise exception 'Выберите отдел'; end if;
  select array_agg(x) into v_ids from (select distinct unnest(p_performer_ids) x) t;
  if v_ids is null then raise exception 'Выберите исполнителя'; end if;
  if (select count(*) from employees where id = any (v_ids)) <> cardinality(v_ids) then raise exception 'Исполнитель не найден'; end if;

  update work_entries set quantity = p_quantity, department_id = p_department, note = nullif(trim(p_note), '') where id = e.id;
  delete from entry_performers where entry_id = e.id;
  for v_emp in select x from unnest(p_performer_ids) with ordinality t(x, n) group by x order by min(n) loop
    i := i + 1;
    insert into entry_performers (entry_id, employee_id, position, share) values (e.id, v_emp, i, round(1.0 / cardinality(v_ids), 6));
  end loop;
  update entry_money set total_kop = greatest(round(p_quantity * unit_price_kop), 1)::bigint where entry_id = e.id;
  perform public.recompute_performer_money(e.id);
end $function$;

CREATE OR REPLACE FUNCTION public.attach_entry_photos(p_entry bigint, p_photos jsonb, p_pos integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ph jsonb;
  n int := 0;
  v_folder text := auth.uid()::text || '/';
  v_has_storage boolean := to_regclass('storage.objects') is not null;
  v_found boolean;
begin
  perform public.assert_entry_store(p_entry);
  if p_photos is null or jsonb_typeof(p_photos) <> 'array' or jsonb_array_length(p_photos) = 0 then return; end if;
  if jsonb_array_length(p_photos) > 3 then raise exception 'Работа %: не больше 3 фото', p_pos; end if;
  for ph in select * from jsonb_array_elements(p_photos) loop
    n := n + 1;
    if coalesce(ph ->> 'path', '') !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$'
       or coalesce(ph ->> 'thumb_path', '') !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}_t\.jpg$'
       or left(ph ->> 'path', length(v_folder)) <> v_folder
       or left(ph ->> 'thumb_path', length(v_folder)) <> v_folder then
      raise exception 'Работа %: фото не найдено', p_pos using errcode = '42501';
    end if;
    if v_has_storage then
      execute 'select exists (select 1 from storage.objects where bucket_id = ''work-photos'' and name = $1)'
        into v_found using ph ->> 'path';
      if not v_found then raise exception 'Работа %: фото ещё не загружено, нажмите «Повторить»', p_pos; end if;
    end if;
    insert into entry_photos (entry_id, position, path, thumb_path, width, height, size_bytes, uploaded_by)
    values (p_entry, n, ph ->> 'path', ph ->> 'thumb_path',
            nullif(ph ->> 'width', '')::int, nullif(ph ->> 'height', '')::int, nullif(ph ->> 'size_bytes', '')::int,
            public.current_employee_id());
    delete from photo_trash where path in (ph ->> 'path', ph ->> 'thumb_path');
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.price_pending_entry(p_entry bigint, p_unit_price_kop bigint, p_add_to_price boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e work_entries%rowtype;
  v_date date;
  v_item bigint;
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  if p_unit_price_kop is null or p_unit_price_kop <= 0 then raise exception 'Цена должна быть больше нуля'; end if;
  select * into e from work_entries where id = p_entry for update;
  if not found or e.status <> 'pending' then raise exception 'Работа уже обработана или не найдена'; end if;
  select work_date into v_date from shifts where id = e.shift_id;

  insert into entry_money (entry_id, unit_price_kop, total_kop, price_source, priced_by)
  values (e.id, p_unit_price_kop, greatest(round(e.quantity * p_unit_price_kop), 1)::bigint, 'manual', public.current_employee_id());
  update work_entries set status = 'priced', reject_comment = null where id = e.id;
  perform public.recompute_performer_money(e.id);

  if p_add_to_price then
    if exists (select 1 from price_items where full_name = e.custom_name) then
      raise exception 'Позиция «%» уже есть в прайсе', e.custom_name;
    end if;
    insert into price_items (full_name, short_name, category, unit_id, origin)
    values (e.custom_name, e.custom_name, 'Добавлено вручную', e.unit_id, 'manual')
    returning id into v_item;
    insert into price_item_prices (price_item_id, price_kop, valid_from, created_by)
    values (v_item, p_unit_price_kop, least(v_date, public.app_today()), public.current_employee_id());
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.reject_entry(p_entry bigint, p_comment text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  if length(trim(coalesce(p_comment, ''))) < 3 then raise exception 'Напишите мастеру, почему работа отклонена'; end if;
  update work_entries set status = 'rejected', reject_comment = trim(p_comment)
   where id = p_entry and status = 'pending';
  if not found then raise exception 'Работа уже обработана или не найдена'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.replace_entry_with_item(p_entry bigint, p_item bigint, p_quantity numeric DEFAULT NULL::numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e work_entries%rowtype;
  it price_items%rowtype;
  v_date date;
  v_qty numeric;
  v_price bigint;
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  select * into e from work_entries where id = p_entry for update;
  if not found or e.status <> 'pending' then raise exception 'Работа уже обработана или не найдена'; end if;
  select * into it from price_items where id = p_item and is_active and not is_material;
  if not found then raise exception 'Позиция прайса не найдена или выключена'; end if;
  if it.unit_id <> e.unit_id and p_quantity is null then
    raise exception 'Единица другая (%): укажите объём', (select code from units where id = it.unit_id);
  end if;
  v_qty := coalesce(p_quantity, e.quantity);
  select work_date into v_date from shifts where id = e.shift_id;
  v_price := public.price_on(it.id, v_date);
  if v_price is null then raise exception 'У позиции нет цены на дату работы'; end if;

  update work_entries
     set price_item_id = it.id, custom_name = null, unit_id = it.unit_id, quantity = v_qty,
         status = 'priced', reject_comment = null
   where id = e.id;
  insert into entry_money (entry_id, unit_price_kop, total_kop, price_source, priced_by)
  values (e.id, v_price, greatest(round(v_qty * v_price), 1)::bigint, 'price_list', public.current_employee_id());
  perform public.recompute_performer_money(e.id);
end $function$;

CREATE OR REPLACE FUNCTION public.resubmit_entry(p_entry bigint, p_custom_name text, p_unit_id smallint, p_quantity numeric, p_note text, p_price_item_id bigint DEFAULT NULL::bigint, p_photos jsonb DEFAULT NULL::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e work_entries%rowtype;
  it price_items%rowtype;
  v_date date;
  v_price bigint;
begin
  perform public.assert_entry_store(p_entry);
  select e2.* into e from work_entries e2 join shifts s on s.id = e2.shift_id
   where e2.id = p_entry and s.author_id = public.current_employee_id() for update of e2;
  if not found then raise exception 'Работа не найдена' using errcode = '42501'; end if;
  if e.status <> 'rejected' then raise exception 'Исправить можно только отклонённую работу'; end if;
  if not public.is_manager() and not public.legacy_shift_allowed() and not exists (select 1 from requests r where r.id = e.request_id and r.status = 'in_work'
       and r.responsible_id = public.current_employee_id() and r.is_open) then
    raise exception 'Заявка уже не у вас в работе — исправить эту работу может МВСО';
  end if;
  if p_quantity is null or p_quantity <= 0 then raise exception 'Объём должен быть больше нуля'; end if;
  select work_date into v_date from shifts where id = e.shift_id;

  -- фото: null — не трогать; массив — заменить набор (оставленные старые + новые)
  if p_photos is not null then
    delete from entry_photos where entry_id = e.id;
    perform public.attach_entry_photos(e.id, p_photos, 1);
  end if;

  if p_price_item_id is not null then
    select * into it from price_items where id = p_price_item_id and is_active and not is_material;
    if not found then raise exception 'Позиция прайса не найдена или выключена'; end if;
    v_price := public.price_on(it.id, v_date);
    if v_price is null then raise exception 'У позиции нет цены на дату работы'; end if;
    update work_entries set price_item_id = it.id, custom_name = null, unit_id = it.unit_id, quantity = p_quantity,
           note = nullif(trim(p_note), ''), status = 'priced', reject_comment = null
     where id = e.id;
    insert into entry_money (entry_id, unit_price_kop, total_kop, price_source)
    values (e.id, v_price, greatest(round(p_quantity * v_price), 1)::bigint, 'price_list');
    perform public.recompute_performer_money(e.id);
  else
    if length(trim(coalesce(p_custom_name, ''))) < 3 then raise exception 'Введите название работы (не короче 3 букв)'; end if;
    if not exists (select 1 from units where id = p_unit_id) then raise exception 'Выберите единицу измерения'; end if;
    update work_entries set custom_name = trim(p_custom_name), unit_id = p_unit_id, quantity = p_quantity,
           note = nullif(trim(p_note), ''), status = 'pending', reject_comment = null
     where id = e.id;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.set_work_helpers(p_entry bigint, p_helper_ids bigint[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  w work_entries;
  v_main bigint;
  v_status text;
  v_ids bigint[];
  v_emp bigint;
  n int;
  i int := 1;
begin
  perform public.assert_entry_store(p_entry);
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  select * into w from work_entries where id = p_entry for update;
  if not found then raise exception 'Работа не найдена'; end if;
  if w.request_id is null then raise exception 'Помощники указываются только у работ по заявке'; end if;
  if w.status = 'rejected' then raise exception 'Работа отклонена — сначала исправьте её'; end if;
  select status into v_status from requests where id = w.request_id for update;
  if public.is_manager() then
    if v_status = 'accepted' then raise exception 'Заявка уже принята — помощников не изменить'; end if;
  elsif (public.my_editable_entry(p_entry)).id is null then
    raise exception 'Помощников указывает мастер, у которого заявка «В работе»' using errcode = '42501';
  end if;
  select author_id into v_main from shifts where id = w.shift_id;

  select array_agg(x order by n0) into v_ids
  from (select x, min(n0) n0 from unnest(coalesce(p_helper_ids, '{}')) with ordinality t(x, n0) where x <> v_main group by x) t;
  if v_ids is not null and (select count(*) from employees where id = any (v_ids) and is_active and role = 'master') <> cardinality(v_ids) then
    raise exception 'Помощник не найден или отключён';
  end if;
  n := 1 + coalesce(cardinality(v_ids), 0);

  delete from entry_performers where entry_id = w.id;
  insert into entry_performers (entry_id, employee_id, position, share) values (w.id, v_main, 1, round(1.0 / n, 6));
  foreach v_emp in array coalesce(v_ids, '{}') loop
    i := i + 1;
    insert into entry_performers (entry_id, employee_id, position, share) values (w.id, v_emp, i, round(1.0 / n, 6));
  end loop;
  perform public.recompute_performer_money(w.id);
end $function$;

CREATE OR REPLACE FUNCTION public.item_prices_for_entry(p_entry bigint, p_items bigint[])
 RETURNS TABLE(item_id bigint, price_kop bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_date date;
begin
  perform public.assert_entry_store(p_entry);
  perform public.require_manager();
  select s.work_date into v_date from work_entries e join shifts s on s.id = e.shift_id where e.id = p_entry;
  if v_date is null then raise exception 'Работа не найдена'; end if;
  return query
    select i.id, public.price_on(i.id, v_date)
    from price_items i
    where i.id = any (p_items);
end $function$;

CREATE OR REPLACE FUNCTION public.can_see_entry(p_entry bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from work_entries e
    join shifts s on s.id = e.shift_id
    join employees au on au.id = s.author_id
    where e.id = p_entry
      and (public.current_store_id() is null or au.store_id = public.current_store_id())
      and (public.is_manager()
           or s.author_id = public.current_employee_id()
           or exists (select 1 from entry_performers p where p.entry_id = e.id and p.employee_id = public.current_employee_id()))
  )
$function$;

CREATE OR REPLACE FUNCTION public.can_edit_request_title(p_id bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select public.current_employee_id() is not null and (
    (public.is_manager() and exists (select 1 from requests where id = p_id
                                     and (public.current_store_id() is null or store_id = public.current_store_id())))
    or exists (select 1 from requests r where r.id = p_id and r.created_by = public.current_employee_id()
               and (public.current_store_id() is null or r.store_id = public.current_store_id())
               and r.is_open and r.status in ('waiting', 'in_work', 'paused')))
$function$;

CREATE OR REPLACE FUNCTION public.request_row(p_id bigint)
 RETURNS TABLE(id bigint, number text, subject text, entries bigint, last_work_date date, plan_minutes integer, spent_minutes integer, state text, carries integer, since date, source text, service text, operation text, description text, itsm_status text, registered_at timestamp without time zone, requester text, is_open boolean, assignee_id bigint, assignee_name text, to_contractor boolean, status text, priority smallint, responsible_id bigint, responsible_name text, taken_at timestamp with time zone, last_activity_at timestamp with time zone, returned_comment text, unread integer, stale_days integer, due_at timestamp without time zone, hold_reason text, hold_number text, pause_request text, pause_requested_at timestamp with time zone, work_days integer, safety boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select x.* from public.requests rr cross join lateral public.list_requests(rr.number, 100000, 'all') x
  where rr.id = p_id and x.id = p_id
    and (public.current_store_id() is null or rr.store_id = public.current_store_id())
$function$;;
