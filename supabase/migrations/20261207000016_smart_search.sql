-- Миграция 49 (тема «Умный поиск»): релевантность поиска работ.
-- Уровни совпадения (меньше = лучше): 1 точное название, 2 префикс, 3 синоним (миграция 47),
-- 4 все слова-подстроки, 5 опечатки/морфология через pg_trgm word_similarity >= 0.4.
-- Сортировка: уровень -> частота использования работы (work_entries) -> короткое название.
-- Короткий запрос (<3 символов) и пустой q — как раньше (полный список/категории).
-- Откат: supabase/rollback/20261207000016_smart_search_down.sql

create extension if not exists pg_trgm;

create index if not exists price_items_search_trgm_idx on public.price_items using gin (search_text gin_trgm_ops) where is_active and not is_material;

CREATE OR REPLACE FUNCTION public.search_price_items(q text DEFAULT ''::text, p_category text DEFAULT NULL::text, p_subcategory text DEFAULT NULL::text, p_limit integer DEFAULT 50, p_work_type text DEFAULT NULL::text)
 RETURNS TABLE(id bigint, short_name text, category text, subcategory text, unit_id smallint, unit_code text, integer_only boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select y.id, y.short_name, y.category, y.subcategory, y.unit_id, y.unit_code, y.integer_only
  from (
    select distinct on (x.id) x.id, x.short_name, x.category, x.subcategory, x.unit_id, x.unit_code, x.integer_only, x.lvl
    from (
      -- (A) список (q пустой или короче 3): весь фильтр по категории/подкатегории/виду, без текстового поиска
      select p.id, p.short_name, p.category, p.subcategory, u.id as unit_id, u.code as unit_code, u.integer_only, 0 as lvl
      from price_items p join units u on u.id = p.unit_id
      where p.is_active and not p.is_material
        and (p_category is null or p.category = p_category)
        and (p_subcategory is null or p.subcategory = p_subcategory)
        and (q is null or length(trim(q)) < 3)
        and (p_work_type is null or p.id in (          select pi.id from price_items pi
            join work_type_categories wtc on wtc.category = pi.category
              and ((wtc.subcategory is null) or (wtc.subcategory = '' and pi.subcategory is null) or (wtc.subcategory = pi.subcategory))
            where wtc.work_type_id in (select wt.id from work_types wt where wt.name = p_work_type and wt.is_active)))
      union
      -- (B) текстовый запрос: 1 точное название, 2 префикс, 4 все слова-подстроки, 5 опечатки/морфология (pg_trgm)
      -- уровень считается ОДИН раз на строку (дорогой word_similarity), фильтр — по готовому уровню
      select p.id, p.short_name, p.category, p.subcategory, u.id, u.code, u.integer_only, p.lvl
      from (
        select p0.id, p0.short_name, p0.category, p0.subcategory, p0.unit_id,
          least(
            case when public.normalize_search(p0.short_name) = public.normalize_search(trim(q)) then 1 else 9 end,
            case when public.normalize_search(p0.short_name) like public.normalize_search(trim(q)) || '%' then 2 else 9 end,
            case when public.search_words_match(p0.search_text, q) then 4 else 9 end,
            case when coalesce(word_similarity(public.normalize_search(trim(q)), p0.search_text), 0) >= 0.4 then 5 else 9 end
          ) as lvl
        from price_items p0
        where p0.is_active and not p0.is_material
          and (p_category is null or p0.category = p_category)
          and (p0.subcategory is null or p0.subcategory = p0.subcategory)
          and length(trim(q)) >= 3
          and (p_work_type is null or p0.id in (          select pi.id from price_items pi
            join work_type_categories wtc on wtc.category = pi.category
              and ((wtc.subcategory is null) or (wtc.subcategory = '' and pi.subcategory is null) or (wtc.subcategory = pi.subcategory))
            where wtc.work_type_id in (select wt.id from work_types wt where wt.name = p_work_type and wt.is_active)))
      ) p
      join units u on u.id = p.unit_id
      where p.lvl < 9
      union
      -- (C) находки по «народным» названиям (синонимам), привязанным к позициям каталога — уровень 3
      select p.id, p.short_name, p.category, p.subcategory, u.id, u.code, u.integer_only, 3 as lvl
      from price_items p
      join units u on u.id = p.unit_id
      join price_item_synonyms sy on sy.price_item_id = p.id
      where p.is_active and not p.is_material
        and (p_category is null or p.category = p_category)
        and (p_subcategory is null or p.subcategory = p_subcategory)
        and length(trim(q)) >= 3
        and public.search_words_match(public.normalize_search(sy.name), q)
        and (p_work_type is null or p.id in (          select pi.id from price_items pi
            join work_type_categories wtc on wtc.category = pi.category
              and ((wtc.subcategory is null) or (wtc.subcategory = '' and pi.subcategory is null) or (wtc.subcategory = pi.subcategory))
            where wtc.work_type_id in (select wt.id from work_types wt where wt.name = p_work_type and wt.is_active)))
    ) x
    order by x.id, x.lvl
  ) y
  join lateral (
    select count(*) as usage
    from work_entries we
    where we.price_item_id = y.id
  ) fr on true
  order by y.lvl, fr.usage desc, length(y.short_name), y.short_name
  limit least(greatest(p_limit, 1), 200)
$function$;
