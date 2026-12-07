-- Миграция 37 (этап 1): изоляция магазинов в отчётах, справочниках и отделах.
-- Отчёты (report_*, team_*, time_stats, admin_entries) — по магазину автора смены;
-- справочники цен (my_price_items, price_categories, search_price_items,
-- admin_price_items, suggest_custom_names) — по магазину номенклатуры;
-- отделы (add_department, set_my_department, set_default_department) — по магазину;
-- create_initiator_request — отдел только своего магазина.
-- Откат: supabase/rollback/20261207000004_multi_store_reports_down.sql

CREATE OR REPLACE FUNCTION public.report_by_month(p_from date, p_to date)
 RETURNS TABLE(month date, total_kop bigint, entries bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select date_trunc('month', s.work_date)::date, sum(m.total_kop)::bigint, count(*)
    from entry_money m
    join work_entries e on e.id = m.entry_id and e.status = 'priced'
    join shifts s on s.id = e.shift_id
    join employees au on au.id = s.author_id and au.store_id = public.current_store_id()
    where s.work_date between p_from and p_to
    group by 1 order by 1;
end $function$;

CREATE OR REPLACE FUNCTION public.report_totals(p_from date, p_to date)
 RETURNS TABLE(total_kop bigint, entries bigint, pending bigint, rejected bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select coalesce(sum(m.total_kop) filter (where e.status = 'priced'), 0)::bigint,
           count(*) filter (where e.status = 'priced'),
           count(*) filter (where e.status = 'pending'),
           count(*) filter (where e.status = 'rejected')
    from work_entries e
    join shifts s on s.id = e.shift_id
    join employees au on au.id = s.author_id and au.store_id = public.current_store_id()
    left join entry_money m on m.entry_id = e.id
    where s.work_date between p_from and p_to;
end $function$;

CREATE OR REPLACE FUNCTION public.report_by_employee(p_from date, p_to date)
 RETURNS TABLE(employee_id bigint, display_name text, in_output_chart boolean, total_kop bigint, entries bigint, shifts bigint, rating numeric, rating_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select emp.id, emp.display_name, emp.in_output_chart, sum(pm.share_kop)::bigint, count(distinct e.id), count(distinct e.shift_id),
           (select round(avg(r.score)::numeric, 1) from request_ratings r
             where r.employee_id = emp.id and r.created_at::date between p_from and p_to),
           (select count(*) from request_ratings r
             where r.employee_id = emp.id and r.created_at::date between p_from and p_to)
    from performer_money pm
    join work_entries e on e.id = pm.entry_id and e.status = 'priced'
    join shifts s on s.id = e.shift_id
    join employees emp on emp.id = pm.employee_id
    where s.work_date between p_from and p_to and emp.store_id = public.current_store_id()
    group by emp.id
    order by 4 desc;
end $function$;

CREATE OR REPLACE FUNCTION public.report_month_employee(p_from date, p_to date)
 RETURNS TABLE(month date, employee_id bigint, display_name text, in_output_chart boolean, total_kop bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select date_trunc('month', s.work_date)::date, emp.id, emp.display_name, emp.in_output_chart, sum(pm.share_kop)::bigint
    from performer_money pm
    join work_entries e on e.id = pm.entry_id and e.status = 'priced'
    join shifts s on s.id = e.shift_id
    join employees emp on emp.id = pm.employee_id
    where s.work_date between p_from and p_to and emp.store_id = public.current_store_id()
    group by 1, emp.id
    order by 1, emp.display_name;
end $function$;

CREATE OR REPLACE FUNCTION public.report_by_work(p_from date, p_to date)
 RETURNS TABLE(category text, name text, unit_code text, quantity numeric, entries bigint, total_kop bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select coalesce(p.category, 'Вне прайса'), coalesce(p.short_name, e.custom_name), u.code,
           sum(e.quantity), count(*), sum(m.total_kop)::bigint
    from work_entries e
    join shifts s on s.id = e.shift_id
    join employees au on au.id = s.author_id and au.store_id = public.current_store_id()
    join entry_money m on m.entry_id = e.id
    join units u on u.id = e.unit_id
    left join price_items p on p.id = e.price_item_id
    where e.status = 'priced' and s.work_date between p_from and p_to
    group by 1, 2, 3
    order by 1, 6 desc;
end $function$;

CREATE OR REPLACE FUNCTION public.report_rows(p_from date, p_to date)
 RETURNS TABLE(work_date date, department_name text, request_number text, name text, unit_code text, quantity numeric, unit_price_kop bigint, entry_total_kop bigint, share_kop bigint, performer_count integer, performer_name text, note text, entry_id bigint, performer_position smallint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select s.work_date, d.name, r.number, coalesce(p.short_name, e.custom_name), u.code, e.quantity,
           m.unit_price_kop, m.total_kop, pm.share_kop,
           (select count(*)::int from entry_performers x where x.entry_id = e.id),
           emp.display_name, e.note, e.id, ep.position
    from work_entries e
    join shifts s on s.id = e.shift_id
    join entry_money m on m.entry_id = e.id
    join entry_performers ep on ep.entry_id = e.id
    join performer_money pm on pm.entry_id = e.id and pm.employee_id = ep.employee_id
    join employees emp on emp.id = ep.employee_id and emp.store_id = public.current_store_id()
    join departments d on d.id = e.department_id
    join units u on u.id = e.unit_id
    left join price_items p on p.id = e.price_item_id
    left join requests r on r.id = e.request_id
    where e.status = 'priced' and s.work_date between p_from and p_to
    order by s.work_date, s.id, e.position, ep.position;
end $function$;

CREATE OR REPLACE FUNCTION public.report_rows_v2(p_from date, p_to date)
 RETURNS TABLE(work_date date, department_name text, request_number text, name text, unit_code text, quantity numeric, unit_price_kop bigint, entry_total_kop bigint, share_kop bigint, performer_count integer, performer_name text, note text, entry_id bigint, performer_position smallint, helper boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select s.work_date, d.name, r.number, coalesce(p.short_name, e.custom_name), u.code, e.quantity,
           m.unit_price_kop, m.total_kop, pm.share_kop,
           (select count(*)::int from entry_performers x where x.entry_id = e.id),
           emp.display_name, e.note, e.id, ep.position,
           (e.request_id is not null and ep.employee_id <> s.author_id)
    from work_entries e
    join shifts s on s.id = e.shift_id
    join entry_money m on m.entry_id = e.id
    join entry_performers ep on ep.entry_id = e.id
    join performer_money pm on pm.entry_id = e.id and pm.employee_id = ep.employee_id
    join employees emp on emp.id = ep.employee_id and emp.store_id = public.current_store_id()
    join departments d on d.id = e.department_id
    join units u on u.id = e.unit_id
    left join price_items p on p.id = e.price_item_id
    left join requests r on r.id = e.request_id
    where e.status = 'priced' and s.work_date between p_from and p_to
    order by s.work_date, s.id, e.position, ep.position;
end $function$;

CREATE OR REPLACE FUNCTION public.team_by_month(p_from date, p_to date)
 RETURNS TABLE(month date, employee_id bigint, display_name text, total_kop bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if public.current_employee_id() is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if not public.is_manager() then return; end if;
  return query
    select date_trunc('month', s.work_date)::date, emp.id, emp.display_name, sum(pm.share_kop)::bigint
    from performer_money pm
    join work_entries e on e.id = pm.entry_id and e.status = 'priced'
    join shifts s on s.id = e.shift_id
    join employees emp on emp.id = pm.employee_id
    where s.work_date between p_from and p_to and emp.role = 'master' and emp.in_output_chart and emp.store_id = public.current_store_id()
    group by 1, emp.id
    order by 1 desc, 4 desc;
end $function$;

CREATE OR REPLACE FUNCTION public.team_rating(p_from date, p_to date)
 RETURNS TABLE(employee_id bigint, display_name text, total_kop bigint, entries bigint, requests bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if public.current_employee_id() is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if not public.is_manager() then return; end if;
  return query
    select emp.id, emp.display_name,
           coalesce(sum(pm.share_kop), 0)::bigint,
           count(distinct e.id),
           count(distinct e.request_id)
    from employees emp
    left join performer_money pm on pm.employee_id = emp.id
      and exists (select 1 from work_entries e2 join shifts s2 on s2.id = e2.shift_id
                  where e2.id = pm.entry_id and e2.status = 'priced' and s2.work_date between p_from and p_to)
    left join work_entries e on e.id = pm.entry_id
    where emp.role = 'master' and emp.is_active and emp.in_output_chart and emp.store_id = public.current_store_id()
    group by emp.id
    order by 3 desc, emp.display_name;
end $function$;

CREATE OR REPLACE FUNCTION public.time_stats(p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare res jsonb;
begin
  perform public.require_manager();
  with tr as (
    select sr.shift_id, sr.request_id, sr.minutes, sr.status, s.work_date
    from shift_requests sr join shifts s on s.id = sr.shift_id
    join employees au on au.id = s.author_id and au.store_id = public.current_store_id()
  ),
  jobs as (
    select 'r' || r.id as job, r.id as request_id, null::bigint as shift_id, sum(t.minutes)::numeric as minutes
    from requests r join tr t on t.request_id = r.id
    where r.state = 'done' and r.store_id = public.current_store_id()
    group by r.id
    having max(t.work_date) between p_from and p_to
    union all
    select 's' || t.shift_id, null, t.shift_id, t.minutes::numeric
    from tr t where t.request_id is null and t.work_date between p_from and p_to
  ),
  job_entries as (
    select j.job, e.id as entry_id, coalesce(p.category, 'Работы вне прайса') as kind, coalesce(m.total_kop, 0) as w
    from jobs j
    join work_entries e on (j.request_id is not null and e.request_id = j.request_id)
                        or (j.shift_id is not null and e.shift_id = j.shift_id and e.request_id is null)
    left join price_items p on p.id = e.price_item_id
    left join entry_money m on m.entry_id = e.id
    where e.status <> 'rejected' and not e.is_imported and j.minutes > 0
  ),
  shares as (
    select je.*, case when sum(je.w) over (partition by je.job) > 0
                      then je.w::numeric / sum(je.w) over (partition by je.job)
                      else 1.0 / count(*) over (partition by je.job) end as share
    from job_entries je
  ),
  job_kind as (
    select sh.job, sh.kind, sum(sh.share) * min(j.minutes) as minutes
    from shares sh join jobs j on j.job = sh.job
    group by sh.job, sh.kind
  ),
  kinds as (
    select kind, count(*) as jobs, avg(minutes) as avg_min,
           percentile_cont(0.5) within group (order by minutes) as median_min
    from job_kind group by kind
  ),
  part as (
    select distinct je.job, ep.employee_id
    from job_entries je join entry_performers ep on ep.entry_id = je.entry_id
  ),
  masters as (
    select pt.employee_id, emp.display_name,
           count(distinct pt.job) filter (where pt.job like 'r%') as requests,
           count(distinct pt.job) as jobs,
           sum(jk.minutes) as minutes, sum(k.avg_min) as expected
    from part pt
    join employees emp on emp.id = pt.employee_id and emp.role = 'master'
    join job_kind jk on jk.job = pt.job
    join kinds k on k.kind = jk.kind
    group by pt.employee_id, emp.display_name
  ),
  activity as (
    select r.id, r.number, r.plan_minutes, r.state, sum(t.minutes)::int as spent,
           min(t.work_date) as since, max(t.work_date) as last_date,
           count(*) filter (where t.status = 'unfinished') as carries
    from requests r join tr t on t.request_id = r.id
    group by r.id
    having max(t.work_date) >= p_from and min(t.work_date) <= p_to
  )
  select jsonb_build_object(
    'kinds', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'jobs', jobs,
                         'avg_minutes', round(avg_min), 'median_minutes', round(median_min::numeric)) order by avg_min desc) from kinds), '[]'),
    'masters', coalesce((select jsonb_agg(jsonb_build_object('employee_id', employee_id, 'display_name', display_name,
                         'requests', requests, 'jobs', jobs, 'minutes', round(minutes), 'expected_minutes', round(expected),
                         'ratio', case when expected > 0 then round(minutes / expected, 3) end) order by display_name) from masters), '[]'),
    'over_plan', coalesce((select jsonb_agg(jsonb_build_object('number', number, 'plan_minutes', plan_minutes,
                         'spent_minutes', spent, 'state', state, 'since', since, 'last_date', last_date) order by spent - plan_minutes desc)
                         from activity where plan_minutes is not null and spent > plan_minutes), '[]'),
    'requests', (select count(*) from activity),
    'carried', (select count(*) from activity where carries > 0),
    'done', (select count(*) from activity where state = 'done'),
    'minutes', (select coalesce(sum(t.minutes), 0) from tr t where t.work_date between p_from and p_to)
  ) into res;
  return res;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_entries(p_from date, p_to date, p_employee bigint DEFAULT NULL::bigint, p_department smallint DEFAULT NULL::smallint, p_request text DEFAULT NULL::text, p_status text DEFAULT NULL::text, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(entry_id bigint, shift_id bigint, work_date date, request_number text, department_id smallint, department_name text, price_item_id bigint, name text, is_custom boolean, unit_code text, integer_only boolean, quantity numeric, note text, status text, reject_comment text, is_imported boolean, unit_price_kop bigint, total_kop bigint, performer_ids bigint[], performer_names text, author_name text, total_rows bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_manager();
  return query
    select e.id, s.id, s.work_date, r.number, d.id, d.name, e.price_item_id, coalesce(p.short_name, e.custom_name),
           e.price_item_id is null, u.code, u.integer_only, e.quantity, e.note, e.status, e.reject_comment, e.is_imported,
           m.unit_price_kop, m.total_kop,
           (select array_agg(ep.employee_id order by ep.position) from entry_performers ep where ep.entry_id = e.id),
           (select string_agg(emp.display_name, ', ' order by ep.position)
              from entry_performers ep join employees emp on emp.id = ep.employee_id where ep.entry_id = e.id),
           a.display_name,
           count(*) over ()
    from work_entries e
    join shifts s on s.id = e.shift_id
    join employees a on a.id = s.author_id and a.store_id = public.current_store_id()
    join departments d on d.id = e.department_id
    join units u on u.id = e.unit_id
    left join price_items p on p.id = e.price_item_id
    left join requests r on r.id = e.request_id
    left join entry_money m on m.entry_id = e.id
    where s.work_date between p_from and p_to
      and (p_employee is null or exists (select 1 from entry_performers ep where ep.entry_id = e.id and ep.employee_id = p_employee))
      and (p_department is null or e.department_id = p_department)
      and (p_request is null or r.number ilike '%' || trim(p_request) || '%')
      and (p_status is null or e.status = p_status)
    order by s.work_date desc, s.id desc, e.position
    limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0);
end $function$;

CREATE OR REPLACE FUNCTION public.my_price_items(p_mode text DEFAULT 'frequent'::text, p_limit integer DEFAULT 15)
 RETURNS TABLE(id bigint, short_name text, category text, subcategory text, unit_id smallint, unit_code text, integer_only boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select p.id, p.short_name, p.category, p.subcategory, u.id, u.code, u.integer_only
  from work_entries e
  join shifts s on s.id = e.shift_id
  join price_items p on p.id = e.price_item_id and p.is_active and not p.is_material and p.store_id = public.current_store_id()
  join units u on u.id = p.unit_id
  where s.author_id = public.current_employee_id()
     or exists (select 1 from entry_performers ep where ep.entry_id = e.id and ep.employee_id = public.current_employee_id())
  group by p.id, u.id
  order by case when p_mode = 'recent' then extract(epoch from max(s.submitted_at)) else count(*) end desc, p.short_name
  limit least(greatest(p_limit, 1), 50)
$function$;

CREATE OR REPLACE FUNCTION public.price_categories()
 RETURNS TABLE(category text, subcategory text, items bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select category, subcategory, count(*)
  from price_items
  where is_active and not is_material and store_id = public.current_store_id()
  group by category, subcategory
  order by category, subcategory nulls first
$function$;

CREATE OR REPLACE FUNCTION public.search_price_items(q text DEFAULT ''::text, p_category text DEFAULT NULL::text, p_subcategory text DEFAULT NULL::text, p_limit integer DEFAULT 50)
 RETURNS TABLE(id bigint, short_name text, category text, subcategory text, unit_id smallint, unit_code text, integer_only boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select p.id, p.short_name, p.category, p.subcategory, u.id, u.code, u.integer_only
  from price_items p join units u on u.id = p.unit_id
  where p.is_active and not p.is_material and p.store_id = public.current_store_id()
    and (p_category is null or p.category = p_category)
    and (p_subcategory is null or p.subcategory = p_subcategory)
    and public.search_words_match(p.search_text, q)
  order by
    -- сначала названия, которые начинаются с запроса, потом где слово встречается раньше
    (public.normalize_search(p.short_name) like public.normalize_search(trim(q)) || '%') desc,
    nullif(strpos(public.normalize_search(p.short_name), split_part(public.normalize_search(trim(q)), ' ', 1)), 0) nulls last,
    length(p.short_name), p.short_name
  limit least(greatest(p_limit, 1), 200)
$function$;

CREATE OR REPLACE FUNCTION public.admin_price_items(q text DEFAULT ''::text, p_filter text DEFAULT 'active'::text, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0, p_id bigint DEFAULT NULL::bigint)
 RETURNS TABLE(id bigint, short_name text, full_name text, category text, subcategory text, unit_id smallint, unit_code text, is_active boolean, is_material boolean, origin text, price_kop bigint, price_valid_from date, total bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_manager() then raise exception 'Доступно только МВСО' using errcode = '42501'; end if;
  return query
    select p.id, p.short_name, p.full_name, p.category, p.subcategory, u.id, u.code,
           p.is_active, p.is_material, p.origin, cur.price_kop, cur.valid_from,
           count(*) over ()
    from price_items p
    join units u on u.id = p.unit_id
    left join lateral (
      select pp.price_kop, pp.valid_from from price_item_prices pp
      where pp.price_item_id = p.id and pp.valid_from <= public.app_today()
      order by pp.valid_from desc limit 1
    ) cur on true
    where p.store_id = public.current_store_id()
      and (p_id is null or p.id = p_id)
      and public.search_words_match(p.search_text, q)
      and case p_filter
            when 'active' then p.is_active and not p.is_material
            when 'inactive' then not p.is_active
            when 'material' then p.is_material
            else true
          end
    order by p.category, p.subcategory nulls first, p.short_name
    limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0);
end $function$;

CREATE OR REPLACE FUNCTION public.suggest_custom_names(q text)
 RETURNS TABLE(kind text, price_item_id bigint, name text, category text, unit_id smallint, unit_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  (select 'price', s.id, s.short_name, s.category, s.unit_id, s.unit_code
   from public.search_price_items(q, null, null, 5) s
   where length(trim(q)) >= 3)
  union all
  (select 'custom', null::bigint, c.custom_name, null::text, c.unit_id, u.code
   from (
     select distinct on (public.normalize_search(e.custom_name)) e.custom_name, e.unit_id, e.created_at
     from work_entries e
     where e.custom_name is not null and e.status = 'priced'
       and exists (select 1 from shifts s join employees au on au.id = s.author_id and au.store_id = public.current_store_id() where s.id = e.shift_id)
       and public.search_words_match(public.normalize_search(e.custom_name), q)
     order by public.normalize_search(e.custom_name), e.created_at desc
   ) c join units u on u.id = c.unit_id
   where length(trim(q)) >= 3
   order by c.created_at desc
   limit 5)
$function$;

CREATE OR REPLACE FUNCTION public.add_department(p_name text)
 RETURNS smallint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_name text := trim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')); v_id smallint;
begin
  if public.current_employee_id() is null and public.current_initiator_id() is null then
    raise exception 'Нет доступа' using errcode = '42501';
  end if;
  if v_name = '' then raise exception 'Напишите название отдела'; end if;
  if length(v_name) > 40 then raise exception 'Слишком длинно: до 40 знаков'; end if;
  select id into v_id from departments where lower(trim(name)) = lower(v_name)
    and store_id = coalesce(public.current_store_id(), public.default_store_id());
  if v_id is not null then return v_id; end if; -- уже есть — вернём его
  insert into departments (name, store_id) values (v_name, coalesce(public.current_store_id(), public.default_store_id())) returning id into v_id;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.set_my_department(p_department_id smallint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me bigint := public.current_initiator_id();
begin
  if me is null then raise exception 'Нет доступа' using errcode = '42501'; end if;
  if not exists (select 1 from departments where id = p_department_id and is_active
    and store_id = (select store_id from employees where id = me)) then
    raise exception 'Отдел не найден';
  end if;
  update employees set department_id = p_department_id where id = me;
end $function$;

CREATE OR REPLACE FUNCTION public.set_default_department(p_id smallint)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_manager() then raise exception 'Доступно только МВСО' using errcode = '42501'; end if;
  if not exists (select 1 from departments where id = p_id and is_active and store_id = public.current_store_id()) then
    raise exception 'Отдел не найден или выключен';
  end if;
  update departments set is_default = false where is_default and id <> p_id and store_id = public.current_store_id();
  update departments set is_default = true where id = p_id;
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
    where id = coalesce(p_department_id, (select department_id from employees where id = me)) and is_active
    and store_id = coalesce((select store_id from employees where id = me), public.default_store_id());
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
    where id = coalesce(p_department_id, (select department_id from employees where id = me)) and is_active
    and store_id = coalesce((select store_id from employees where id = me), public.default_store_id());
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
