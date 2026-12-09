-- Откат миграции 47: вернуть исходные функции поиска/подсказок и удалить таблицы.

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

drop table if exists public.custom_name_exclusions;
drop table if exists public.price_item_synonyms;
