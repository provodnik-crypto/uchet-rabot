-- Миграция 46 (этап 2): импорт ITSM — мульти-магазинная починка.
-- 1) request_import_apply: вставка заявок конфликтовала по удалённому в миграции 35 индексу
--    requests(number) (тот же класс бага, что и submit_shift_core в миграции 45) — импорт
--    падал с 42P10. Теперь on conflict (store_id, number).
-- 2) МВСО может загружать выгрузку только своего магазина (офис без магазина — любой).
-- Откат: supabase/rollback/20261207000013_import_store_down.sql

CREATE OR REPLACE FUNCTION public.request_import_apply(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_employee_id();
  v_import bigint;
  v_new int;
  v_closed int := 0;
  v_bad text;
begin
  perform public.require_manager();
  if jsonb_typeof(p -> E'rows') is distinct from E'array' then raise exception E'\u041d\u0435\u0442 \u0441\u0442\u0440\u043e\u043a \u0434\u043b\u044f \u0437\u0430\u0433\u0440\u0443\u0437\u043a\u0438'; end if;

  select x ->> E'store_code' into v_bad
  from jsonb_array_elements(p -> E'rows') x
  where not exists (select 1 from stores s where s.code = x ->> E'store_code' and s.is_active)
  limit 1;
  if found then raise exception E'\u041c\u0430\u0433\u0430\u0437\u0438\u043d\u0430 % \u043d\u0435\u0442 \u0432 \u0441\u043f\u0440\u0430\u0432\u043e\u0447\u043d\u0438\u043a\u0435', coalesce(v_bad, E'(\u043f\u0443\u0441\u0442\u043e)'); end if;

  -- МВСО грузит выгрузку только своего магазина (офис без магазина — любой)
  if public.current_store_id() is not null then
    select x ->> E'store_code' into v_bad
    from jsonb_array_elements(p -> E'rows') x
    where x ->> E'store_code' is distinct from (select s.code from stores s where s.id = public.current_store_id())
    limit 1;
    if found then raise exception E'\u0412 \u0444\u0430\u0439\u043b\u0435 \u0435\u0441\u0442\u044c \u0437\u0430\u044f\u0432\u043a\u0438 \u0434\u0440\u0443\u0433\u043e\u0433\u043e \u043c\u0430\u0433\u0430\u0437\u0438\u043d\u0430' using errcode = '42501'; end if;
  end if;

  insert into request_imports (created_by, window_from, window_to, file_rows, new_rows, existing_rows,
                               outside_rows, error_rows, closed_rows)
  values (me, nullif(p ->> E'window_from', E'')::date, nullif(p ->> E'window_to', E'')::date,
          coalesce((p ->> E'file_rows')::int, 0), 0, coalesce((p ->> E'existing_rows')::int, 0),
          coalesce((p ->> E'outside_rows')::int, 0), coalesce((p ->> E'error_rows')::int, 0), 0)
  returning id into v_import;

  with ins as (
    insert into requests (number, source, store_id, department_id, service, operation, description, subject, itsm_status,
                          registered_at, requester, created_by, import_id, due_at)
    select x ->> E'number', E'itsm', s.id, (select e.department_id from employees e where e.id = me),
           nullif(trim(x ->> E'service'), E''), nullif(trim(x ->> E'operation'), E''),
           nullif(trim(x ->> E'description'), E''), nullif(trim(x ->> E'operation'), E''),
           nullif(trim(x ->> E'status'), E''), (x ->> E'registered_at')::timestamp,
           nullif(trim(x ->> E'requester'), E''), me, v_import, nullif(x ->> E'due_at', E'')::timestamp
    from jsonb_array_elements(p -> E'rows') x
    join stores s on s.code = x ->> E'store_code'
    on conflict (store_id, number) do nothing
    returning 1
  )
  select count(*) into v_new from ins;

  if jsonb_typeof(p -> E'due_updates') = E'array' then
    update requests r set due_at = (x ->> E'due_at')::timestamp
    from jsonb_array_elements(p -> E'due_updates') x
    where r.number = x ->> E'number' and r.source = E'itsm' and nullif(x ->> E'due_at', E'') is not null
      and r.due_at is distinct from (x ->> E'due_at')::timestamp;
  end if;

  if jsonb_typeof(p -> E'close_ids') = E'array' then
    update requests r set is_open = false, closed_at = now(), closed_by = me
    where r.id in (select (v)::bigint from jsonb_array_elements_text(p -> E'close_ids') v)
      and r.source = E'itsm' and r.is_open and r.status not in (E'in_work', E'paused', E'review');
    get diagnostics v_closed = row_count;
  end if;

  update request_imports set new_rows = v_new, closed_rows = v_closed,
         existing_rows = existing_rows + (jsonb_array_length(p -> E'rows') - v_new)
  where id = v_import;
  return jsonb_build_object(E'import_id', v_import, E'inserted', v_new,
                            E'skipped', jsonb_array_length(p -> E'rows') - v_new, E'closed', v_closed);
end $function$;
