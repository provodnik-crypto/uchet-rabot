-- Откат миграции 42.
DELETE FROM public.stores WHERE code IN ('012', '016', '030', '036', '067', '087', '088', '089', '110', '124');

DROP FUNCTION IF EXISTS public.app_timezone();
CREATE OR REPLACE FUNCTION public.app_timezone()
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select 'Asia/Yekaterinburg' $function$;

UPDATE public.price_items SET store_id = 1 WHERE store_id IS NULL AND NOT EXISTS (
  select 1 from price_items p2 where p2.store_id = 1);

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
end $function$;;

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
end $function$;;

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
end $function$;;
