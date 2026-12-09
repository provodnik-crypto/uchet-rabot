-- Миграция 47 (этап 2): «народные» названия работ вне каталога.
-- 1) price_item_synonyms — ручные названия работ, привязанные к позициям каталога;
--    search_price_items находит позицию и по её синониму (покраска -> Окраска ...).
-- 2) custom_name_exclusions — названия, исключённые из подсказок (suggest_custom_names);
--    история работ, отчёты и деньги не меняются.
-- Откат: supabase/rollback/20261207000014_price_synonyms_down.sql

create table public.price_item_synonyms (
  id bigint generated always as identity primary key,
  price_item_id bigint not null references public.price_items(id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now()
);
create unique index price_item_synonyms_item_name_uq on public.price_item_synonyms (price_item_id, lower(trim(name)));
create unique index price_item_synonyms_name_uq on public.price_item_synonyms (lower(trim(name)));

create table public.custom_name_exclusions (
  id bigint generated always as identity primary key,
  name_norm text not null,
  name_sample text not null,
  created_at timestamptz not null default now()
);
create unique index custom_name_exclusions_norm_uq on public.custom_name_exclusions (name_norm);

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
       and not exists (select 1 from custom_name_exclusions x where x.name_norm = public.normalize_search(e.custom_name))
     order by public.normalize_search(e.custom_name), e.created_at desc
   ) c join units u on u.id = c.unit_id
   where length(trim(q)) >= 3
   order by c.created_at desc
   limit 5)
$function$;
