-- Миграция 42 (этап 2): единый прайс, часовые пояса, магазины региона 7.
-- 1) Прайс общий для всех магазинов: price_items.store_id очищен (справочник един),
--    функции прайса без фильтра магазина (правки и история цен работают как в Тюмени).
-- 2) stores.timezone (по умолчанию Asia/Yekaterinburg); app_timezone() — пояс магазина
--    текущего пользователя (даты заявок, смен и отчётов считаются по поясу магазина).
-- 3) Созданы 10 магазинов региона 7 (031 Тюмень уже есть).
-- Откат: supabase/rollback/20261207000009_unified_price_tz_down.sql

ALTER TABLE public.stores ADD COLUMN IF NOT EXISTS timezone text NOT NULL DEFAULT 'Asia/Yekaterinburg';

UPDATE public.price_items SET store_id = NULL WHERE store_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.app_timezone()
 RETURNS text
 LANGUAGE sql
 STABLE
AS $function$
  select coalesce((select s.timezone from public.stores s where s.id = public.current_store_id()), 'Asia/Yekaterinburg')
$function$;

CREATE OR REPLACE FUNCTION public.my_price_items(p_mode text DEFAULT 'frequent'::text, p_limit integer DEFAULT 15)
 RETURNS TABLE(id bigint, short_name text, category text, subcategory text, unit_id smallint, unit_code text, integer_only boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select p.id, p.short_name, p.category, p.subcategory, u.id, u.code, u.integer_only
  from work_entries e
  join shifts s on s.id = e.shift_id
  join price_items p on p.id = e.price_item_id and p.is_active and not p.is_material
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
  where is_active and not is_material
  group by category, subcategory
  order by category, subcategory nulls first
$function$;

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
    where s.work_date between p_from and p_to
    group by emp.id
    order by 4 desc;
end $function$;;

CREATE OR REPLACE FUNCTION public.price_categories()
 RETURNS TABLE(category text, subcategory text, items bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select category, subcategory, count(*)
  from price_items
  where is_active and not is_material
  group by category, subcategory
  order by category, subcategory nulls first
$function$;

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
    where s.work_date between p_from and p_to
    group by emp.id
    order by 4 desc;
end $function$;;

CREATE OR REPLACE FUNCTION public.search_price_items(q text DEFAULT ''::text, p_category text DEFAULT NULL::text, p_subcategory text DEFAULT NULL::text, p_limit integer DEFAULT 50)
 RETURNS TABLE(id bigint, short_name text, category text, subcategory text, unit_id smallint, unit_code text, integer_only boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select p.id, p.short_name, p.category, p.subcategory, u.id, u.code, u.integer_only
  from price_items p join units u on u.id = p.unit_id
  where p.is_active and not p.is_material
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

CREATE OR REPLACE FUNCTION public.set_default_department(p_id smallint)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_manager() then raise exception 'Доступно только МВСО' using errcode = '42501'; end if;
  if not exists (select 1 from departments where id = p_id and is_active) then
    raise exception 'Отдел не найден или выключен';
  end if;
  update departments set is_default = false where is_default and id <> p_id;
  update departments set is_default = true where id = p_id;
end $function$;;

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
    where (p_id is null or p.id = p_id)
      and public.search_words_match(p.search_text, q)
      and case p_filter
            when 'active' then p.is_active and not p.is_material
            when 'inactive' then not p.is_active
            when 'material' then p.is_material
            else true
          end
    order by p.category, p.subcategory nulls first, p.short_name
    limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0);
end $function$;;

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
       and public.search_words_match(public.normalize_search(e.custom_name), q)
     order by public.normalize_search(e.custom_name), e.created_at desc
   ) c join units u on u.id = c.unit_id
   where length(trim(q)) >= 3
   order by c.created_at desc
   limit 5)
$function$;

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
    where s.work_date between p_from and p_to and emp.role = 'master' and emp.in_output_chart
    group by 1, emp.id
    order by 1 desc, 4 desc;
end $function$;;

INSERT INTO public.stores (code, name, timezone) VALUES
  ('012', 'Новосибирск Мега', 'Asia/Novosibirsk'),
  ('016', 'Омск Мега', 'Asia/Omsk'),
  ('030', 'Новосибирск 2 Фабричный', 'Asia/Novosibirsk'),
  ('036', 'Барнаул Павловский', 'Asia/Barnaul'),
  ('067', 'Новосибирск 3 Родники', 'Asia/Novosibirsk'),
  ('087', 'Сургут', 'Asia/Yekaterinburg'),
  ('088', 'Омск 2 Амурская', 'Asia/Omsk'),
  ('089', 'Барнаул 2 Правобережный', 'Asia/Barnaul'),
  ('110', 'Тюмень 2 Тобольский тракт', 'Asia/Yekaterinburg'),
  ('124', 'Новосибирск 4 Гигант', 'Asia/Novosibirsk')
ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, timezone = EXCLUDED.timezone;
