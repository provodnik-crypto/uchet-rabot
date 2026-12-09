-- Откат миграции 48 «Виды работ»: вернуть search_price_items без p_work_type, удалить таблицы.

drop function if exists public.search_price_items(text, text, text, integer, text);

CREATE OR REPLACE FUNCTION public.search_price_items(q text DEFAULT ''::text, p_category text DEFAULT NULL::text, p_subcategory text DEFAULT NULL::text, p_limit integer DEFAULT 50)
 RETURNS TABLE(id bigint, short_name text, category text, subcategory text, unit_id smallint, unit_code text, integer_only boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select x.id, x.short_name, x.category, x.subcategory, x.unit_id, x.unit_code, x.integer_only
  from (
    select p.id, p.short_name, p.category, p.subcategory, u.id as unit_id, u.code as unit_code, u.integer_only
    from price_items p join units u on u.id = p.unit_id
    where p.is_active and not p.is_material
      and (p_category is null or p.category = p_category)
      and (p_subcategory is null or p.subcategory = p_subcategory)
      and public.search_words_match(p.search_text, q)
    union
    -- находки по «народным» названиям (синонимам), привязанным к позициям каталога
    select p.id, p.short_name, p.category, p.subcategory, u.id, u.code, u.integer_only
    from price_items p
    join units u on u.id = p.unit_id
    join price_item_synonyms sy on sy.price_item_id = p.id
    where p.is_active and not p.is_material
      and (p_category is null or p.category = p_category)
      and (p_subcategory is null or p.subcategory = p_subcategory)
      and public.search_words_match(public.normalize_search(sy.name), q)
  ) x
  order by
    -- сначала названия, которые начинаются с запроса, потом где слово встречается раньше
    (public.normalize_search(x.short_name) like public.normalize_search(trim(q)) || '%') desc,
    nullif(strpos(public.normalize_search(x.short_name), split_part(public.normalize_search(trim(q)), ' ', 1)), 0) nulls last,
    length(x.short_name), x.short_name
  limit least(greatest(p_limit, 1), 200)
$function$;

grant execute on function public.search_price_items(text, text, text, integer) to anon, authenticated, service_role;

drop table if exists public.work_type_categories;
drop table if exists public.work_types;
