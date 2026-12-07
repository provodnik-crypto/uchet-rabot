-- Миграция 34 (этап 1 «мульти-магазины»): фундамент изоляции магазинов.
-- Только добавляет. Откат: supabase/rollback/20261207000001_multi_store_foundation_down.sql
-- 1) store_counters — свой счётчик номеров заявок на каждый магазин (начинается с 1).
-- 2) next_request_number(p_store) — атомарная выдача следующего номера магазина.
-- 3) current_store_id() — магазин текущего сотрудника.
-- 4) departments.store_id, price_items.store_id — справочники привязаны к магазину
--    (существующие строки отнесены к текущему единственному магазину).

CREATE TABLE IF NOT EXISTS public.store_counters (
  store_id smallint PRIMARY KEY REFERENCES public.stores(id),
  last_number integer NOT NULL DEFAULT 0
);

INSERT INTO public.store_counters (store_id, last_number)
SELECT s.id,
       coalesce((SELECT max(r.number::bigint) FROM public.requests r
                  WHERE r.store_id = s.id AND r.number ~ '^[0-9]+$'), 0)
FROM public.stores s
ON CONFLICT (store_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.next_request_number(p_store smallint)
 RETURNS text
 LANGUAGE sql
 VOLATILE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  INSERT INTO public.store_counters (store_id, last_number)
  VALUES (p_store, 1)
  ON CONFLICT (store_id) DO UPDATE SET last_number = public.store_counters.last_number + 1
  RETURNING last_number::text
$function$;

CREATE OR REPLACE FUNCTION public.current_store_id()
 RETURNS smallint
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT e.store_id FROM public.employees e WHERE e.id = public.current_employee_id()
$function$;

ALTER TABLE public.departments ADD COLUMN IF NOT EXISTS store_id smallint REFERENCES public.stores(id);
UPDATE public.departments SET store_id = public.default_store_id() WHERE store_id IS NULL;

ALTER TABLE public.price_items ADD COLUMN IF NOT EXISTS store_id smallint REFERENCES public.stores(id);
UPDATE public.price_items SET store_id = public.default_store_id() WHERE store_id IS NULL;

ALTER TABLE public.store_counters ENABLE ROW LEVEL SECURITY;
