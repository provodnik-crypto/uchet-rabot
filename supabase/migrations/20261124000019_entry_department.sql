-- 20261124000019_entry_department.sql
-- Отдел работы берётся из ЗАЯВКИ (инициатор сам выбирает свой отдел; требование заказчика 25.11).
-- Порядок: department_id заявки -> значение от клиента (совместимость со старыми сборками) -> отдел сотрудника.
-- Клиент больше не обязан передавать department_id. Отдел должен быть активным.
-- Откат: supabase/rollback/20261124000019_entry_department_down.sql (прежняя версия: отдел только из формы).
CREATE OR REPLACE FUNCTION public.insert_work_entry(p_shift shifts, p_req bigint, p_entry jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

declare
  v_pos int := coalesce((select max(position) from work_entries where shift_id = p_shift.id), 0) + 1;
  v_dept smallint;
  v_qty numeric; v_item price_items; v_unit units; v_price bigint; v_perf bigint[]; v_entry_id bigint; v_emp bigint; i int := 0;
begin
  -- \u041e\u0442\u0434\u0435\u043b \u0440\u0430\u0431\u043e\u0442\u044b \u2014 \u043e\u0442\u0434\u0435\u043b \u0437\u0430\u044f\u0432\u043a\u0438 (\u0438\u043d\u0438\u0446\u0438\u0430\u0442\u043e\u0440 \u0441\u0430\u043c \u0432\u044b\u0431\u0438\u0440\u0430\u0435\u0442 \u0441\u0432\u043e\u0439 \u043e\u0442\u0434\u0435\u043b; \u0442\u0440\u0435\u0431\u043e\u0432\u0430\u043d\u0438\u0435 25.11).
  -- \u0417\u0430\u043f\u0430\u0441\u043d\u044b\u0435 \u0432\u0430\u0440\u0438\u0430\u043d\u0442\u044b: \u0442\u043e, \u0447\u0442\u043e \u043f\u0440\u0438\u0441\u043b\u0430\u043b \u043a\u043b\u0438\u0435\u043d\u0442 (\u0441\u043e\u0432\u043c\u0435\u0441\u0442\u0438\u043c\u043e\u0441\u0442\u044c \u0441\u043e \u0441\u0442\u0430\u0440\u044b\u043c\u0438 \u0441\u0431\u043e\u0440\u043a\u0430\u043c\u0438), \u043f\u043e\u0442\u043e\u043c \u043e\u0442\u0434\u0435\u043b \u0441\u043e\u0442\u0440\u0443\u0434\u043d\u0438\u043a\u0430.
  select department_id into v_dept from requests where id = p_req;
  if v_dept is null then v_dept := nullif(trim(coalesce(p_entry ->> E'department_id', E'')), E'')::smallint; end if;
  if v_dept is null then select department_id into v_dept from employees where id = public.current_employee_id(); end if;
  if v_dept is null then raise exception E'\u041d\u0435 \u043e\u043f\u0440\u0435\u0434\u0435\u043b\u0451\u043d \u043e\u0442\u0434\u0435\u043b \u2014 \u043e\u0431\u0440\u0430\u0442\u0438\u0442\u0435\u0441\u044c \u043a \u041c\u0412\u0421\u041e'; end if;
  if not exists (select 1 from departments where id = v_dept and is_active) then
    raise exception E'\u041e\u0442\u0434\u0435\u043b \u0437\u0430\u044f\u0432\u043a\u0438 \u0432\u044b\u043a\u043b\u044e\u0447\u0435\u043d \u2014 \u043e\u0431\u0440\u0430\u0442\u0438\u0442\u0435\u0441\u044c \u043a \u041c\u0412\u0421\u041e';
  end if;
  begin
    v_qty := (p_entry ->> E'quantity')::numeric;
  exception when others then
    raise exception E'\u041e\u0431\u044a\u0451\u043c \u0434\u043e\u043b\u0436\u0435\u043d \u0431\u044b\u0442\u044c \u0447\u0438\u0441\u043b\u043e\u043c';
  end;
  if v_qty is null or v_qty <= 0 then raise exception E'\u041e\u0431\u044a\u0451\u043c \u0434\u043e\u043b\u0436\u0435\u043d \u0431\u044b\u0442\u044c \u0431\u043e\u043b\u044c\u0448\u0435 \u043d\u0443\u043b\u044f'; end if;
  if v_qty <> round(v_qty, 3) then raise exception E'\u041e\u0431\u044a\u0451\u043c: \u043d\u0435 \u0431\u043e\u043b\u044c\u0448\u0435 \u0442\u0440\u0451\u0445 \u0437\u043d\u0430\u043a\u043e\u0432 \u043f\u043e\u0441\u043b\u0435 \u0437\u0430\u043f\u044f\u0442\u043e\u0439'; end if;
  if p_entry ? E'price_item_id' and p_entry ->> E'price_item_id' is not null then
    select * into v_item from price_items where id = (p_entry ->> E'price_item_id')::bigint and is_active and not is_material;
    if not found then raise exception E'\u041f\u043e\u0437\u0438\u0446\u0438\u044f \u043f\u0440\u0430\u0439\u0441\u0430 \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u0430 \u0438\u043b\u0438 \u0432\u044b\u043a\u043b\u044e\u0447\u0435\u043d\u0430'; end if;
    select * into v_unit from units where id = v_item.unit_id;
    v_price := public.price_on(v_item.id, p_shift.work_date);
    if v_price is null then raise exception E'\u0423 \u043f\u043e\u0437\u0438\u0446\u0438\u0438 \u00ab%\u00bb \u043d\u0435\u0442 \u0446\u0435\u043d\u044b \u043d\u0430 \u044d\u0442\u0443 \u0434\u0430\u0442\u0443', v_item.short_name; end if;
  else
    v_item := null;
    if length(trim(coalesce(p_entry ->> E'custom_name', E''))) < 3 then raise exception E'\u0412\u0432\u0435\u0434\u0438\u0442\u0435 \u043d\u0430\u0437\u0432\u0430\u043d\u0438\u0435 \u0440\u0430\u0431\u043e\u0442\u044b (\u043d\u0435 \u043a\u043e\u0440\u043e\u0447\u0435 3 \u0431\u0443\u043a\u0432)'; end if;
    select * into v_unit from units where id = (p_entry ->> E'unit_id')::smallint;
    if not found then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435 \u0435\u0434\u0438\u043d\u0438\u0446\u0443 \u0438\u0437\u043c\u0435\u0440\u0435\u043d\u0438\u044f'; end if;
    v_price := null;
  end if;
  if v_unit.integer_only and v_qty <> trunc(v_qty) then
    raise exception E'\u0414\u043b\u044f \u00ab%\u00bb \u043e\u0431\u044a\u0451\u043c \u0434\u043e\u043b\u0436\u0435\u043d \u0431\u044b\u0442\u044c \u0446\u0435\u043b\u044b\u043c \u0447\u0438\u0441\u043b\u043e\u043c', v_unit.code;
  end if;
  select array_agg(distinct x::bigint) into v_perf from jsonb_array_elements_text(coalesce(p_entry -> E'performer_ids', E'[]'::jsonb)) x;
  if v_perf is null or cardinality(v_perf) = 0 then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435 \u0438\u0441\u043f\u043e\u043b\u043d\u0438\u0442\u0435\u043b\u044f'; end if;
  if (select count(*) from employees where id = any (v_perf) and is_active and role in (E'master', E'manager')) <> cardinality(v_perf) then
    raise exception E'\u0418\u0441\u043f\u043e\u043b\u043d\u0438\u0442\u0435\u043b\u044c \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d \u0438\u043b\u0438 \u043e\u0442\u043a\u043b\u044e\u0447\u0451\u043d';
  end if;

  insert into work_entries (shift_id, position, request_id, department_id, price_item_id, custom_name, unit_id, quantity, note, status)
  values (p_shift.id, v_pos, p_req, v_dept, v_item.id,
          case when v_item.id is null then trim(p_entry ->> E'custom_name') end,
          v_unit.id, v_qty, nullif(trim(p_entry ->> E'note'), E''),
          case when v_item.id is null then E'pending' else E'priced' end)
  returning id into v_entry_id;
  for v_emp in
    select x::bigint from jsonb_array_elements_text(p_entry -> E'performer_ids') with ordinality as t(x, n) group by x order by min(n)
  loop
    i := i + 1;
    insert into entry_performers (entry_id, employee_id, position, share) values (v_entry_id, v_emp, i, round(1.0 / cardinality(v_perf), 6));
  end loop;
  perform public.attach_entry_photos(v_entry_id, p_entry -> E'photos', v_pos);
  if v_item.id is not null then
    insert into entry_money (entry_id, unit_price_kop, total_kop, price_source)
    values (v_entry_id, v_price, round(v_qty * v_price)::bigint, E'price_list');
    perform public.recompute_performer_money(v_entry_id);
  end if;
  update shifts set updated_at = now() where id = p_shift.id;
  return v_entry_id;
end 
$function$;
