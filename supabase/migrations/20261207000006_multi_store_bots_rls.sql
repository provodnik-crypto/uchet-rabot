-- Миграция 39 (этап 1): боты и RLS.
-- bot_notify_managers — опциональный p_store (уведомляем только МВСО своего магазина);
-- bot_on_initiator_request — передаёт магазин новой заявки;
-- insert_work_entry — сторож магазина для работ мастера;
-- RLS requests_select — сотрудник видит заявки только своего магазина (пользователь без магазина — все).
-- Откат: supabase/rollback/20261207000006_multi_store_bots_rls_down.sql

CREATE OR REPLACE FUNCTION public.bot_notify_managers(p_message text, p_important boolean DEFAULT false, p_store smallint DEFAULT NULL)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record;
begin
  for r in
    select login from employees
    where role = 'manager' and is_active and coalesce(login, '') <> ''
      and (p_store is null or store_id = p_store)
  loop
    perform public.bot_send(r.login, p_message, p_important);
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.bot_on_initiator_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_from text;
  v_req text;
  v_reg text;
  v_mob text;
  v_msg text;
begin
  if new.source is distinct from 'initiator' then return new; end if;
  select e.display_name || ' (' || e.ldap_code || ')' into v_from
  from employees e where e.id = new.created_by;
  select nullif(trim(new.contact_phone), ''), nullif(trim(e.work_phone), ''), nullif(trim(ic.mobile), '')
    into v_req, v_reg, v_mob
  from employees e
  left join initiator_contacts ic on ic.employee_id = e.id
  where e.id = new.created_by;
  v_msg := E'LM сервис: новая заявка № ' || coalesce(new.number, new.id::text) || E'\n'
    || coalesce(nullif(trim(new.subject), ''), coalesce(new.operation, '')) ||
    (case when coalesce(new.operation, '') <> '' then E'\nКатегория: ' || new.operation else '' end) ||
    (case when coalesce(new.place, '') <> '' then E'\nМесто: ' || new.place else '' end) ||
    (case when v_req is not null then E'\nТелефон: ' || v_req else '' end) ||
    (case when v_reg is not null and v_reg is distinct from v_req then E'\nРабочий телефон: ' || v_reg else '' end) ||
    (case when v_mob is not null and v_mob is distinct from v_req and v_mob is distinct from v_reg then E'\nМобильный: ' || v_mob else '' end) ||
    (case when coalesce(v_from, '') <> '' then E'\nОт: ' || v_from else '' end) ||
    (case when new.priority = 1 then E'\nСрочно' else '' end) ||
    (case when new.safety is true then E'\n⚠️ Заявка связана с безопасностью' else '' end);
  perform public.bot_notify_managers(v_msg, new.priority = 1, new.store_id);
  if new.safety is true then
    perform public.bot_send(coalesce(public.bot_state_get('safety_specialist_login'), ''), v_msg, true);
  end if;
  return new;
end
$function$;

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
  perform public.assert_request_store(p_req);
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

DROP POLICY IF EXISTS requests_select ON public.requests;
CREATE POLICY requests_select ON public.requests FOR SELECT USING (
  public.initiator_request_visible(id)
  or (public.current_employee_id() is not null
      and (public.current_store_id() is null or store_id = public.current_store_id()))
);;
