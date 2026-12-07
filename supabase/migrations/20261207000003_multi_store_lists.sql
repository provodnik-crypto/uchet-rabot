-- Миграция 36 (этап 1): изоляция магазинов в списках и дашбордах МВСО.
-- list_requests, pending_queue, masters_now, request_counts, review_count,
-- manager_dashboard, awaiting_totals, list_department_counts, list_employees,
-- list_master_reports, manager_rating_summary — всё фильтруется по магазину сотрудника.
-- Откат: supabase/rollback/20261207000003_multi_store_lists_down.sql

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
    order by r.is_open desc, (r.pause_request is not null) desc, (r.status = E'review') desc, r.safety desc nulls last, r.priority, greatest(
               (select max(s.work_date) from work_entries e join shifts s on s.id = e.shift_id where e.request_id = r.id)::timestamp,
               (select max(s.work_date) from shift_requests x join shifts s on s.id = x.shift_id where x.request_id = r.id)::timestamp,
               r.registered_at, r.created_at::timestamp) desc nulls last
    limit least(greatest(p_limit, 1), 300);
end $function$;

CREATE OR REPLACE FUNCTION public.pending_queue()
 RETURNS TABLE(entry_id bigint, work_date date, submitted_at timestamp with time zone, request_number text, department_name text, custom_name text, unit_id smallint, unit_code text, quantity numeric, note text, author_name text, performer_names text, hint_price_kop bigint, hint_date date)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select e.id, s.work_date, s.submitted_at, r.number, d.name, e.custom_name, u.id, u.code, e.quantity, e.note,
           a.display_name,
           (select string_agg(emp.display_name, ', ' order by ep.position)
              from entry_performers ep join employees emp on emp.id = ep.employee_id where ep.entry_id = e.id),
           h.unit_price_kop, h.work_date
    from work_entries e
    join shifts s on s.id = e.shift_id
    join employees a on a.id = s.author_id and a.store_id = public.current_store_id()
    join departments d on d.id = e.department_id
    join units u on u.id = e.unit_id
    left join requests r on r.id = e.request_id
    -- подсказка: последняя цена такой же работы вне прайса с той же единицей
    left join lateral (
      select m.unit_price_kop, s2.work_date
      from work_entries e2 join entry_money m on m.entry_id = e2.id join shifts s2 on s2.id = e2.shift_id
        join employees a2 on a2.id = s2.author_id and a2.store_id = public.current_store_id()
      where e2.custom_name is not null and e2.status = 'priced' and e2.unit_id = e.unit_id
        and regexp_replace(public.normalize_search(e2.custom_name), '\s+', ' ', 'g')
          = regexp_replace(public.normalize_search(e.custom_name), '\s+', ' ', 'g')
      order by s2.work_date desc, e2.id desc limit 1
    ) h on true
    where e.status = 'pending'
    order by s.work_date, e.id;
end $function$;

CREATE OR REPLACE FUNCTION public.masters_now()
 RETURNS TABLE(employee_id bigint, display_name text, request_id bigint, number text, operation text, priority smallint, taken_at timestamp with time zone, spent_minutes integer, plan_minutes integer, pause_request text, paused integer, returned boolean, work_days integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select e.id, e.display_name, r.id, r.number, coalesce(r.operation, r.subject), r.priority, r.taken_at,
           (select coalesce(sum(x.minutes), 0)::int from shift_requests x where x.request_id = r.id), r.plan_minutes,
           r.pause_request,
           (select count(*)::int from requests p where p.responsible_id = e.id and p.status = 'paused' and p.is_open),
           r.returned_comment is not null, public.request_work_days(r.taken_at)
    from employees e
    left join requests r on r.responsible_id = e.id and r.status = 'in_work' and r.is_open
    where e.is_active and e.role = 'master' and e.store_id = public.current_store_id()
    order by r.id is null, r.taken_at, e.display_name;
end $function$;

CREATE OR REPLACE FUNCTION public.request_counts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return (select jsonb_build_object(
            'waiting', count(*) filter (where status = 'waiting'),
            'in_work', count(*) filter (where status = 'in_work'),
            'review', count(*) filter (where status = 'review'),
            'paused', count(*) filter (where status = 'paused'),
            'contractor', count(*) filter (where status = 'contractor'))
          from requests where is_open and status <> 'accepted' and store_id = public.current_store_id());
end $function$;

CREATE OR REPLACE FUNCTION public.review_count()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case when public.is_manager() then (select count(*)::int from requests where status = 'review' and store_id = public.current_store_id()) else 0 end
$function$;

CREATE OR REPLACE FUNCTION public.manager_dashboard()
 RETURNS TABLE(pending_count bigint, month_total_kop bigint, month_entries bigint, month_requests bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_from date := date_trunc('month', public.app_today())::date;
begin
  perform public.require_manager();
  return query
    select (select count(*) from work_entries e
             join shifts s on s.id = e.shift_id
             join employees au on au.id = s.author_id and au.store_id = public.current_store_id()
             where e.status = 'pending'),
           coalesce((select sum(m.total_kop) from entry_money m join work_entries e on e.id = m.entry_id
                     join shifts s on s.id = e.shift_id
                     join employees au on au.id = s.author_id and au.store_id = public.current_store_id() where e.status = 'priced' and s.work_date >= v_from), 0)::bigint,
           (select count(*) from work_entries e join shifts s on s.id = e.shift_id
             join employees au on au.id = s.author_id and au.store_id = public.current_store_id()
             where e.status = 'priced' and s.work_date >= v_from),
           (select count(distinct ev.request_id) from request_events ev
             join requests r on r.id = ev.request_id
             where ev.kind = 'accept' and ev.created_at >= v_from and r.store_id = public.current_store_id())::bigint;
end $function$;

CREATE OR REPLACE FUNCTION public.awaiting_totals(p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return (select jsonb_build_object('entries', count(*)::int, 'total_kop', coalesce(sum(m.total_kop), 0))
          from work_entries w join shifts s on s.id = w.shift_id
          left join entry_money m on m.entry_id = w.id
          join employees au on au.id = s.author_id and au.store_id = public.current_store_id()
          where w.status = 'awaiting' and s.work_date between p_from and p_to);
end $function$;

CREATE OR REPLACE FUNCTION public.list_department_counts()
 RETURNS TABLE(department_id integer, total integer, no_account integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT is_manager() THEN
    RAISE EXCEPTION E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430';
  END IF;
  RETURN QUERY
  SELECT e.department_id::int,
         count(*)::int,
         count(*) FILTER (WHERE e.user_id IS NULL)::int
  FROM employees e
  WHERE e.is_active AND e.department_id IS NOT NULL AND e.store_id = public.current_store_id()
  GROUP BY e.department_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_employees(p_search text DEFAULT NULL::text, p_department integer DEFAULT NULL::integer, p_role text DEFAULT NULL::text, p_no_account boolean DEFAULT NULL::boolean, p_offset integer DEFAULT 0)
 RETURNS TABLE(id bigint, display_name text, icon integer, role employee_role, has_account boolean, is_active boolean, login text, ldap_code text, department_id integer, department text, position_name text, ldap_exact boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_manager() then
    raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = '42501';
  end if;
  return query
  select e.id, e.display_name, e.icon::integer, e.role, coalesce(e.has_account, false), e.is_active,
         e.login, e.ldap_code, e.department_id::integer, d.name, e.position,
         (p_search is not null and e.ldap_code = p_search)
  from employees e
  left join departments d on d.id = e.department_id
  where e.store_id = public.current_store_id()
    and (p_role is null or e.role::text = p_role)
    and (p_department is null or e.department_id = p_department)
    and (p_no_account is null or p_no_account = (e.user_id is null))
    and (
      p_search is null
      or e.display_name ilike '%' || normalize_search(p_search) || '%'
      or (p_search ~ '^\d{4,}$' and e.ldap_code like p_search || '%')
    )
  order by e.display_name, d.name nulls last
  limit 50 offset coalesce(p_offset, 0);
end
$function$;

CREATE OR REPLACE FUNCTION public.list_master_reports(p_open boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return coalesce((select jsonb_agg(jsonb_build_object(
           'id', m.id, 'text', m.text, 'status', m.status, 'answer', m.answer, 'created_at', m.created_at, 'kind', m.kind,
           'author', e.display_name, 'request_id', m.request_id,
           'request_number', (select r.number from requests r where r.id = m.request_id),
           'about_request', m.about_request, 'about_number', (select r.number from requests r where r.id = m.about_request),
           'photos', public.report_photos(m.id)) order by (m.status in ('new', 'read')) desc, m.created_at desc)
    from (select * from master_reports
          where (not p_open or status in ('new', 'read') or created_at > now() - interval '30 days')
            and exists (select 1 from employees ea where ea.id = master_reports.author_id and ea.store_id = public.current_store_id())
          order by created_at desc limit 100) m
    join employees e on e.id = m.author_id), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.manager_rating_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  tz text := public.app_timezone();
  v_month_start timestamptz := date_trunc('month', now() at time zone tz);
  v_prev_start timestamptz := date_trunc('month', now() at time zone tz) - interval '1 month';
  v jsonb;
begin
  if not public.is_manager() then raise exception 'Нет доступа' using errcode = '42501'; end if;
  select jsonb_build_object(
    'count', coalesce(cur.cnt, 0),
    'avg', case when coalesce(cur.cnt, 0) > 0 then round(cur.avg_score::numeric, 1) end,
    'fives', coalesce(cur.fives, 0), 'fours', coalesce(cur.fours, 0), 'threes', coalesce(cur.threes, 0),
    'twos', coalesce(cur.twos, 0), 'ones', coalesce(cur.ones, 0),
    'prev_count', coalesce(prev.cnt, 0),
    'prev_avg', case when coalesce(prev.cnt, 0) > 0 then round(prev.avg_score::numeric, 1) end)
  into v
  from
    (select count(*) cnt, avg(score) avg_score,
            count(*) filter (where score = 5) fives, count(*) filter (where score = 4) fours,
            count(*) filter (where score = 3) threes, count(*) filter (where score = 2) twos,
            count(*) filter (where score = 1) ones
     from request_ratings
     where exists (select 1 from requests rr where rr.id = request_ratings.request_id and rr.store_id = public.current_store_id())
       and created_at >= v_month_start and created_at < v_month_start + interval '1 month') cur,
    (select count(*) cnt, avg(score) avg_score
     from request_ratings
     where exists (select 1 from requests rr where rr.id = request_ratings.request_id and rr.store_id = public.current_store_id())
       and created_at >= v_prev_start and created_at < v_prev_start + interval '1 month') prev;
  return v;
end $function$;
