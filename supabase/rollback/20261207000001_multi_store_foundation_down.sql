-- Откат миграции 34: убрать фундамент мульти-магазинов.

DROP FUNCTION IF EXISTS public.current_store_id();
DROP FUNCTION IF EXISTS public.next_request_number(p_store smallint);
DROP TABLE IF EXISTS public.store_counters;

ALTER TABLE public.price_items DROP COLUMN IF EXISTS store_id;
ALTER TABLE public.departments DROP COLUMN IF EXISTS store_id;
