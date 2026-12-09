-- Миграция 48 (тема «Виды работ»): справочник видов + маппинг категорий каталога.
-- work_types — 9 видов работ (порядок rank согласован с заказчиком);
-- work_type_categories — какой (категория, подкатегория) каталога входит в вид:
--   subcategory IS NULL  — категория входит целиком;
--   subcategory = ''     — только позиции этой категории с NULL-подкатегорией (служебное значение);
--   subcategory = 'X'    — только подкатегория X.
-- list_work_types() — виды с живым количеством позиций.
-- search_price_items + p_work_type (NULL = без фильтра); смена сигнатуры -> DROP старой.
-- RLS: обе таблицы только чтение (authenticated/anon), запись не нужна.
-- Откат: supabase/rollback/20261207000015_work_types_down.sql

create table public.work_types (
  id bigint generated always as identity primary key,
  name text not null unique,
  rank int not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.work_type_categories (
  id bigint generated always as identity primary key,
  work_type_id bigint not null references public.work_types(id) on delete cascade,
  category text not null,
  subcategory text
);

create unique index work_type_categories_uq on public.work_type_categories (work_type_id, category, coalesce(subcategory, ''));

alter table public.work_types enable row level security;
alter table public.work_type_categories enable row level security;
create policy work_types_select on public.work_types for select to authenticated, anon using (true);
create policy work_type_categories_select on public.work_type_categories for select to authenticated, anon using (true);

grant select on public.work_types, public.work_type_categories to anon, authenticated, service_role;

insert into public.work_types (rank, name) values
  (1, E'\u041e\u0442\u0434\u0435\u043b\u043a\u0430'),
  (2, E'\u042d\u043b\u0435\u043a\u0442\u0440\u0438\u043a\u0430'),
  (3, E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438'),
  (4, E'\u0414\u0435\u043c\u043e\u043d\u0442\u0430\u0436'),
  (5, E'\u0412\u043e\u0440\u043e\u0442\u0430, \u043e\u043a\u043d\u0430, \u0434\u0432\u0435\u0440\u0438'),
  (6, E'\u0422\u043e\u0440\u0433\u043e\u0432\u043e\u0435 \u043e\u0431\u043e\u0440\u0443\u0434\u043e\u0432\u0430\u043d\u0438\u0435'),
  (7, E'\u041a\u0440\u043e\u0432\u043b\u044f \u0438 \u0444\u0430\u0441\u0430\u0434'),
  (8, E'\u0411\u043b\u0430\u0433\u043e\u0443\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e'),
  (9, E'\u041f\u0440\u043e\u0447\u0435\u0435');

insert into public.work_type_categories (work_type_id, category, subcategory)
select wt.id, v.category, v.subcategory
from (values
  (E'\u041e\u0442\u0434\u0435\u043b\u043a\u0430', E'\u0423\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e \u0438 \u043e\u0442\u0434\u0435\u043b\u043a\u0430 \u0432\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0445 \u0441\u0442\u0435\u043d, \u043f\u043e\u0442\u043e\u043b\u043a\u043e\u0432 \u0438 \u043f\u0435\u0440\u0435\u0433\u043e\u0440\u043e\u0434\u043e\u043a', null),
  (E'\u041e\u0442\u0434\u0435\u043b\u043a\u0430', E'\u0423\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e \u043f\u043e\u043b\u043e\u0432', null),
  (E'\u042d\u043b\u0435\u043a\u0442\u0440\u0438\u043a\u0430', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u042d\u043b\u0435\u043a\u0442\u0440\u043e\u0441\u043d\u0430\u0431\u0436\u0435\u043d\u0438\u0435 \u0438 \u043e\u0441\u0432\u0435\u0449\u0435\u043d\u0438\u0435'),
  (E'\u042d\u043b\u0435\u043a\u0442\u0440\u0438\u043a\u0430', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u042d\u043b\u0435\u043a\u0442\u0440\u043e\u0443\u0441\u0442\u0430\u043d\u043e\u0432\u043e\u0447\u043d\u044b\u0435 \u0438\u0437\u0434\u0435\u043b\u0438\u044f'),
  (E'\u042d\u043b\u0435\u043a\u0442\u0440\u0438\u043a\u0430', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u041a\u0430\u0431\u0435\u043b\u044c\u043d\u044b\u0435 \u043c\u0430\u0433\u0438\u0441\u0442\u0440\u0430\u043b\u0438 \u0438 \u0440\u0430\u0437\u0432\u043e\u0434\u043a\u0438'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E''),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0410\u0432\u0442\u043e\u043c\u0430\u0442\u0438\u0447\u0435\u0441\u043a\u0430\u044f \u043f\u043e\u0436\u0430\u0440\u043d\u0430\u044f \u0441\u0438\u0433\u043d\u0430\u043b\u0438\u0437\u0430\u0446\u0438\u044f'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0410\u0432\u0442\u043e\u043c\u0430\u0442\u0438\u0447\u0435\u0441\u043a\u0430\u044f \u0443\u0441\u0442\u0430\u043d\u043e\u0432\u043a\u0430 \u0433\u0430\u0437\u043e\u0432\u043e\u0433\u043e \u043f\u043e\u0436\u0430\u0440\u043e\u0442\u0443\u0448\u0435\u043d\u0438\u044f'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u044f\u044f \u043b\u0438\u0432\u043d\u0435\u0432\u0430\u044f \u043a\u0430\u043d\u0430\u043b\u0438\u0437\u0430\u0446\u0438\u044f'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u041a\u0430\u043d\u0430\u043b\u0438\u0437\u0430\u0446\u0438\u044f \u043f\u0440\u043e\u0438\u0437\u0432\u043e\u0434\u0441\u0442\u0432\u0435\u043d\u043d\u043e-\u0431\u044b\u0442\u043e\u0432\u0430\u044f'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u041a\u043e\u043d\u0434\u0438\u0446\u0438\u043e\u043d\u0438\u0440\u043e\u0432\u0430\u043d\u0438\u0435'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u041c\u043e\u043d\u0442\u0430\u0436\u043d\u044b\u0435 \u0440\u0430\u0431\u043e\u0442\u044b \u0441\u0438\u0441\u0442\u0435\u043c\u044b \u0434\u044b\u043c\u043e\u0443\u0434\u0430\u043b\u0435\u043d\u0438\u044f'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0421\u0438\u0441\u0442\u0435\u043c\u0430 \u0432\u0435\u043d\u0442\u0438\u043b\u044f\u0446\u0438\u0438'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0421\u0438\u0441\u0442\u0435\u043c\u0430 \u0433\u043e\u0440\u044f\u0447\u0435\u0433\u043e/\u0445\u043e\u043b\u043e\u0434\u043d\u043e\u0433\u043e \u0432\u043e\u0434\u043e\u0441\u043d\u0430\u0431\u0436\u0435\u043d\u0438\u044f'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0421\u0438\u0441\u0442\u0435\u043c\u0430 \u043e\u0442\u043e\u043f\u043b\u0435\u043d\u0438\u044f'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0421\u0438\u0441\u0442\u0435\u043c\u0430 \u043f\u0440\u043e\u0442\u0438\u0432\u043e\u043f\u043e\u0436\u0430\u0440\u043d\u043e\u0433\u043e \u0432\u043e\u0434\u043e\u043f\u0440\u043e\u0432\u043e\u0434\u0430'),
  (E'\u0418\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', E'\u0412\u043d\u0443\u0442\u0440\u0438\u043f\u043b\u043e\u0449\u0430\u0434\u043e\u0447\u043d\u044b\u0435 \u043d\u0430\u0440\u0443\u0436\u043d\u044b\u0435 \u0438\u043d\u0436\u0435\u043d\u0435\u0440\u043d\u044b\u0435 \u0441\u0435\u0442\u0438', null),
  (E'\u0414\u0435\u043c\u043e\u043d\u0442\u0430\u0436', E'\u0414\u0435\u043c\u043e\u043d\u0442\u0430\u0436 \u0437\u0434\u0430\u043d\u0438\u0439, \u0441\u0442\u0440\u043e\u0435\u043d\u0438\u0439, \u0441\u043e\u043e\u0440\u0443\u0436\u0435\u043d\u0438\u0439', null),
  (E'\u0414\u0435\u043c\u043e\u043d\u0442\u0430\u0436', E'\u0420\u0430\u0437\u0431\u043e\u0440\u043a\u0430 \u043f\u043e\u043a\u0440\u044b\u0442\u0438\u0439 \u043f\u043e\u043b\u043e\u0432', null),
  (E'\u0412\u043e\u0440\u043e\u0442\u0430, \u043e\u043a\u043d\u0430, \u0434\u0432\u0435\u0440\u0438', E'\u0412\u043e\u0440\u043e\u0442\u0430, \u043e\u043a\u043d\u0430, \u0434\u0432\u0435\u0440\u0438', null),
  (E'\u0422\u043e\u0440\u0433\u043e\u0432\u043e\u0435 \u043e\u0431\u043e\u0440\u0443\u0434\u043e\u0432\u0430\u043d\u0438\u0435', E'\u0420\u0430\u0431\u043e\u0442\u044b \u0441 \u0442\u043e\u0440\u0433\u043e\u0432\u044b\u043c \u043e\u0431\u043e\u0440\u0443\u0434\u043e\u0432\u0430\u043d\u0438\u0435\u043c', null),
  (E'\u041a\u0440\u043e\u0432\u043b\u044f \u0438 \u0444\u0430\u0441\u0430\u0434', E'\u0423\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e \u043a\u0440\u043e\u0432\u043b\u0438', null),
  (E'\u041a\u0440\u043e\u0432\u043b\u044f \u0438 \u0444\u0430\u0441\u0430\u0434', E'\u0423\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e \u043d\u0430\u0440\u0443\u0436\u043d\u044b\u0445 \u0441\u0442\u0435\u043d', null),
  (E'\u0411\u043b\u0430\u0433\u043e\u0443\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e', E'\u0411\u043b\u0430\u0433\u043e\u0443\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e', null),
  (E'\u041f\u0440\u043e\u0447\u0435\u0435', E'\u0411\u0435\u0437 \u043a\u0430\u0442\u0435\u0433\u043e\u0440\u0438\u0438', null),
  (E'\u041f\u0440\u043e\u0447\u0435\u0435', E'\u0414\u043e\u0431\u0430\u0432\u043b\u0435\u043d\u043e \u0432\u0440\u0443\u0447\u043d\u0443\u044e', null),
  (E'\u041f\u0440\u043e\u0447\u0435\u0435', E'\u0423\u0441\u0442\u0440\u043e\u0439\u0441\u0442\u0432\u043e \u0444\u0443\u043d\u0434\u0430\u043c\u0435\u043d\u0442\u043e\u0432', null)
) as v(wt_name, category, subcategory)
join public.work_types wt on wt.name = v.wt_name;

CREATE OR REPLACE FUNCTION public.search_price_items(q text DEFAULT ''::text, p_category text DEFAULT NULL::text, p_subcategory text DEFAULT NULL::text, p_limit integer DEFAULT 50, p_work_type text DEFAULT NULL::text)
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
      and (
        p_work_type is null or p.id in (
          select pi.id from price_items pi
          join work_type_categories wtc on wtc.category = pi.category
            and ((wtc.subcategory is null) or (wtc.subcategory = '' and pi.subcategory is null) or (wtc.subcategory = pi.subcategory))
          where wtc.work_type_id in (select wt.id from work_types wt where wt.name = p_work_type and wt.is_active)
        )
      )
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
      and (
        p_work_type is null or p.id in (
          select pi.id from price_items pi
          join work_type_categories wtc on wtc.category = pi.category
            and ((wtc.subcategory is null) or (wtc.subcategory = '' and pi.subcategory is null) or (wtc.subcategory = pi.subcategory))
          where wtc.work_type_id in (select wt.id from work_types wt where wt.name = p_work_type and wt.is_active)
        )
      )
      and public.search_words_match(public.normalize_search(sy.name), q)
  ) x
  order by
    -- сначала названия, которые начинаются с запроса, потом где слово встречается раньше
    (public.normalize_search(x.short_name) like public.normalize_search(trim(q)) || '%') desc,
    nullif(strpos(public.normalize_search(x.short_name), split_part(public.normalize_search(trim(q)), ' ', 1)), 0) nulls last,
    length(x.short_name), x.short_name
  limit least(greatest(p_limit, 1), 200)
$function$;

drop function if exists public.search_price_items(text, text, text, integer);


CREATE OR REPLACE FUNCTION public.list_work_types()
 RETURNS TABLE(id bigint, name text, items bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select wt.id, wt.name,
    (select count(*) from price_items pi
     join work_type_categories wtc on wtc.work_type_id = wt.id and wtc.category = pi.category
      and ((wtc.subcategory is null) or (wtc.subcategory = '' and pi.subcategory is null) or (wtc.subcategory = pi.subcategory))
     where pi.is_active and not pi.is_material) as items
  from work_types wt
  where wt.is_active
  order by wt.rank, wt.name
$function$;

grant execute on function public.list_work_types() to anon, authenticated, service_role;
grant execute on function public.search_price_items(text, text, text, integer, text) to anon, authenticated, service_role;
