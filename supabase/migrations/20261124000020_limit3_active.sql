-- req1: master active in-work requests limit 3 (25.11.2026)
-- helpers not counted (responsible_id only); paused not counted; limit in max_active_requests()

CREATE OR REPLACE FUNCTION public.max_active_requests()
 RETURNS integer
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ SELECT 3 $function$;

CREATE OR REPLACE FUNCTION public.active_request_count(p_emp bigint, p_except bigint DEFAULT NULL::bigint)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ SELECT count(*)::int FROM requests WHERE responsible_id = p_emp AND status = 'in_work' AND is_open AND id IS DISTINCT FROM p_except $function$;;

CREATE OR REPLACE FUNCTION public.assert_free(p_emp bigint, p_except bigint, p_self boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform 1 from employees where id = p_emp for update;
  if public.active_request_count(p_emp, p_except) >= public.max_active_requests() then
    if p_self then
      raise exception '\u0423 \u0432\u0430\u0441 \u0443\u0436\u0435 3 \u0437\u0430\u044f\u0432\u043a\u0438 \u0432 \u0440\u0430\u0431\u043e\u0442\u0435 \u2014 \u0437\u0430\u0432\u0435\u0440\u0448\u0438\u0442\u0435 \u0438\u043b\u0438 \u043f\u043e\u0441\u0442\u0430\u0432\u044c\u0442\u0435 \u043d\u0430 \u043f\u0430\u0443\u0437\u0443 \u043e\u0434\u043d\u0443 \u0438\u0437 \u043d\u0438\u0445';
    else
      raise exception '\u0423 \u043c\u0430\u0441\u0442\u0435\u0440\u0430 \u0443\u0436\u0435 3 \u0437\u0430\u044f\u0432\u043a\u0438 \u0432 \u0440\u0430\u0431\u043e\u0442\u0435 \u2014 \u043d\u0430\u0437\u043d\u0430\u0447\u044c\u0442\u0435 \u043f\u043e\u0437\u0436\u0435 \u0438\u043b\u0438 \u043f\u043e\u0441\u0442\u0430\u0432\u044c\u0442\u0435 \u0437\u0430\u044f\u0432\u043a\u0435 \u00ab\u0421\u0440\u043e\u0447\u043d\u043e\u00bb';
    end if;
  end if;
end $function$;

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
  v_id bigint;
  v_number text;
begin
  if me is null then raise exception '\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = '42501'; end if;
  if not v_manager then raise exception '\u0421\u043e\u0437\u0434\u0430\u0432\u0430\u0442\u044c \u0437\u0430\u044f\u0432\u043a\u0438 \u043c\u043e\u0436\u0435\u0442 \u0442\u043e\u043b\u044c\u043a\u043e \u041c\u0412\u0421\u041e. \u0421\u043e\u043e\u0431\u0449\u0438\u0442\u0435 \u0435\u043c\u0443: \u00ab\u0417\u0430\u044f\u0432\u043a\u0438\u00bb \u2192 \u00ab\u0421\u043e\u043e\u0431\u0449\u0438\u0442\u044c \u041c\u0412\u0421\u041e\u00bb.'; end if;
  if length(trim(coalesce(p_title, ''))) < 3 then raise exception '\u041d\u0430\u043f\u0438\u0448\u0438\u0442\u0435, \u0447\u0442\u043e \u043d\u0443\u0436\u043d\u043e \u0441\u0434\u0435\u043b\u0430\u0442\u044c'; end if;
  if length(trim(p_title)) > 200 then raise exception '\u0421\u043b\u0438\u0448\u043a\u043e\u043c \u0434\u043b\u0438\u043d\u043d\u043e: \u0434\u043e 200 \u0437\u043d\u0430\u043a\u043e\u0432, \u043f\u043e\u0434\u0440\u043e\u0431\u043d\u043e\u0441\u0442\u0438 \u2014 \u043d\u0438\u0436\u0435'; end if;
  if p_assignee is not null and (not v_manager or not exists (
    select 1 from employees where id = p_assignee and is_active and role = 'master')) then
    raise exception '\u041d\u0430\u0437\u043d\u0430\u0447\u0438\u0442\u044c \u043c\u043e\u0436\u0435\u0442 \u0442\u043e\u043b\u044c\u043a\u043e \u041c\u0412\u0421\u041e \u2014 \u0438 \u0442\u043e\u043b\u044c\u043a\u043e \u043c\u0430\u0441\u0442\u0435\u0440\u0443';
  end if;
  if not v_manager then
    perform 1 from employees where id = me for update;
    v_busy := public.active_request_count(me) >= public.max_active_requests();
  end if;
  select coalesce(e.store_id, public.default_store_id()) into v_store from employees e where e.id = me;
  v_number := nextval('public.manual_request_seq')::text;
  insert into requests (number, source, store_id, operation, subject, description, registered_at, created_by,
                        status, responsible_id, taken_at, assignee_id, last_activity_at)
  values (v_number, 'manual', v_store, trim(p_title), trim(p_title), nullif(trim(coalesce(p_details, '')), ''),
          (now() at time zone public.app_timezone()), me,
          case when v_manager or v_busy then 'waiting' else 'in_work' end,
          case when v_manager or v_busy then null else me end,
          case when v_manager or v_busy then null else now() end,
          case when v_busy then me else p_assignee end, now())
  returning id into v_id;
  insert into request_events (request_id, kind, author_id, to_status, comment)
  values (v_id, 'create', me, case when v_manager or v_busy then 'waiting' else 'in_work' end, '\u0417\u0430\u044f\u0432\u043a\u0430 \u2116 ' || v_number);
  if not v_manager and not v_busy then
    insert into request_events (request_id, kind, author_id, from_status, to_status) values (v_id, 'take', me, 'waiting', 'in_work');
  elsif v_busy then
    insert into request_events (request_id, kind, author_id, comment)
    values (v_id, 'assign', me, '\u041d\u0430\u0437\u043d\u0430\u0447\u0435\u043d\u0430 \u0441\u0435\u0431\u0435: \u0432\u043e\u0437\u044c\u043c\u0451\u0442\u0435 \u043f\u043e\u0441\u043b\u0435 \u0442\u0435\u043a\u0443\u0449\u0435\u0439 \u0437\u0430\u044f\u0432\u043a\u0438');
  elsif p_assignee is not null then
    insert into request_events (request_id, kind, author_id, comment)
    values (v_id, 'assign', me, '\u041d\u0430\u0437\u043d\u0430\u0447\u0435\u043d\u0430: ' || (select display_name from employees where id = p_assignee));
  end if;
  return jsonb_build_object('id', v_id, 'number', v_number, 'queued', v_busy);
end $function$
;

CREATE OR REPLACE FUNCTION public.resume_next(p_emp bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n requests;
begin
  if p_emp is null then return; end if;
  perform 1 from employees where id = p_emp for update;
  if public.active_request_count(p_emp) >= public.max_active_requests() then return; end if;
  select * into n from requests
  where responsible_id = p_emp and status = 'paused' and is_open and hold_reason in ('returned', 'urgent')
  order by (hold_reason = 'returned') desc, paused_at, id
  limit 1 for update;
  if n.id is null then return; end if;
  update requests set status = 'in_work', hold_reason = null, hold_for = null, paused_at = null where id = n.id;
  perform public.log_request_event(n.id, 'resume', 'paused', 'in_work',
    case n.hold_reason when 'returned' then '\u0421\u043d\u043e\u0432\u0430 \u0432 \u0440\u0430\u0431\u043e\u0442\u0435: \u0432\u0435\u0440\u043d\u0443\u043b\u0438 \u043d\u0430 \u0434\u043e\u0440\u0430\u0431\u043e\u0442\u043a\u0443' else '\u0421\u043d\u043e\u0432\u0430 \u0432 \u0440\u0430\u0431\u043e\u0442\u0435 \u043f\u043e\u0441\u043b\u0435 \u0441\u0440\u043e\u0447\u043d\u043e\u0439' end);
end $function$
;

CREATE OR REPLACE FUNCTION public.return_request(p_id bigint, p_comment text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r requests;
begin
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
end $function$
;

CREATE OR REPLACE FUNCTION public.set_request_open(p_id bigint, p_open boolean, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r requests;
begin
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
end $function$
;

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
  perform public.require_manager();
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception '\u0417\u0430\u044f\u0432\u043a\u0430 \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u0430'; end if;
  if r.status in ('review', 'accepted') then raise exception '\u0417\u0430\u044f\u0432\u043a\u0430 \u0443\u0436\u0435 \u043e\u0442\u043f\u0440\u0430\u0432\u043b\u0435\u043d\u0430 \u043d\u0430 \u043f\u0440\u043e\u0432\u0435\u0440\u043a\u0443'; end if;
  -- прежний ответственный освобождается, если заявка была у него активной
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
end $function$
;

DROP INDEX IF EXISTS public.requests_one_active_uq;
