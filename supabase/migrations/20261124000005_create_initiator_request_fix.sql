-- Исправление (24.11.2026): при применении 20261124000004_safety.sql через /pg/query кириллица в теле
-- create_initiator_request исказилась (список категорий и тексты ошибок) — инициатор не мог создать заявку,
-- текст ошибки приходил «кракозябрами». Здесь функция пересоздана: ВСЕ кириллические тексты записаны
-- ASCII-эскейпами E'\uXXXX' — файл в чистом ASCII, кодировка транспорта на результат не влияет.
-- Заодно (просьба заказчика 24.11.2026): причина срочности больше не нужна — поле «Почему срочно»
-- убрано из приложения, urgent_reason всегда null, приоритет 1 задаёт кнопка «Срочно. Заявка связана с безопасностью».
-- Откат: supabase/rollback/20261124000005_create_initiator_request_fix_down.sql
--
-- Проверка издателю ПОСЛЕ применения (должно вернуть is_new = true, cyr_ok = true):
--   select pronargs = 10 as is_new, position('Замена' in prosrc) > 0 as cyr_ok
--     from pg_proc where proname = 'create_initiator_request';
-- Проверка соседней темы «причина закрытия» (если cyr_ok = false — тексты тоже исказились при применении):
--   select proname, position('Закройте' in prosrc) > 0 or position('причину' in prosrc) > 0 as cyr_ok
--     from pg_proc where proname in ('set_request_open', 'decide_master_report') and pronargs > 2;

comment on column public.requests.safety is E'\u0417\u0430\u044f\u0432\u043a\u0430 \u0441\u0432\u044f\u0437\u0430\u043d\u0430 \u0441 \u0431\u0435\u0437\u043e\u043f\u0430\u0441\u043d\u043e\u0441\u0442\u044c\u044e (\u043a\u043d\u043e\u043f\u043a\u0430 \u00ab\u0421\u0440\u043e\u0447\u043d\u043e. \u0417\u0430\u044f\u0432\u043a\u0430 \u0441\u0432\u044f\u0437\u0430\u043d\u0430 \u0441 \u0431\u0435\u0437\u043e\u043f\u0430\u0441\u043d\u043e\u0441\u0442\u044c\u044e\u00bb \u0443 \u0438\u043d\u0438\u0446\u0438\u0430\u0442\u043e\u0440\u0430)';

-- ---------- create_initiator_request: версия с p_safety, без причины срочности, тексты в ASCII-эскейпах ----------
create or replace function public.create_initiator_request(
  p_category text, p_description text, p_department_id smallint, p_place text,
  p_due date default null, p_urgent boolean default false, p_urgent_reason text default null,
  p_materials text default null, p_photos jsonb default '[]'::jsonb,
  p_safety boolean default false
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me bigint := public.current_initiator_id();
  v_cat text := trim(coalesce(p_category, ''));
  v_desc text; v_place text; v_mat text;
  v_store smallint; v_dept smallint; v_id bigint; v_number text;
  v_has_storage boolean := to_regclass('storage.objects') is not null;
  v_found boolean; v_folder text; ph jsonb; v_n int := 0;
  v_pen_id bigint; v_pen_number text;
  v_categories text[] := array[E'\u0414\u0435\u043c\u043e\u043d\u0442\u0430\u0436', E'\u0417\u0430\u043c\u0435\u043d\u0430', E'\u0420\u0435\u043c\u043e\u043d\u0442', E'\u041e\u043a\u043b\u0435\u0439\u043a\u0430', E'\u0420\u0430\u0437\u043c\u0435\u0449\u0435\u043d\u0438\u0435', E'\u041f\u043e\u043a\u0440\u0430\u0441\u043a\u0430', E'\u0421\u0431\u043e\u0440\u043a\u0430', E'\u0414\u0440\u0443\u0433\u043e\u0435'];
begin
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = '42501'; end if;
  -- шлюз: сначала оцените выполненную заявку
  select r.id, r.number into v_pen_id, v_pen_number
    from requests r
    where r.created_by = me and r.status = 'accepted'
      and not exists (select 1 from request_ratings g where g.request_id = r.id)
    order by r.registered_at asc limit 1;
  if v_pen_id is not null then raise exception E'\u0421\u043d\u0430\u0447\u0430\u043b\u0430 \u043e\u0446\u0435\u043d\u0438\u0442\u0435 \u0437\u0430\u044f\u0432\u043a\u0443 \u2116 %', v_pen_number; end if;
  if not (v_cat = any (v_categories)) then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435 \u043a\u0430\u0442\u0435\u0433\u043e\u0440\u0438\u044e \u0437\u0430\u044f\u0432\u043a\u0438'; end if;
  v_desc := trim(regexp_replace(coalesce(p_description, ''), '\s+', ' ', 'g'));
  if length(v_desc) < 3 then raise exception E'\u041e\u043f\u0438\u0448\u0438\u0442\u0435 \u0437\u0430\u0434\u0430\u0447\u0443'; end if;
  if length(v_desc) > 200 then raise exception E'\u0421\u043b\u0438\u0448\u043a\u043e\u043c \u0434\u043b\u0438\u043d\u043d\u043e: \u0434\u043e 200 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
  perform public.assert_clean_text(v_desc, E'\u0412 \u043e\u043f\u0438\u0441\u0430\u043d\u0438\u0438');
  select id into v_dept from departments
    where id = coalesce(p_department_id, (select department_id from employees where id = me)) and is_active;
  if v_dept is null then raise exception E'\u0412\u044b\u0431\u0435\u0440\u0438\u0442\u0435 \u043e\u0442\u0434\u0435\u043b'; end if;
  v_place := nullif(trim(regexp_replace(coalesce(p_place, ''), '\s+', ' ', 'g')), '');
  if v_place is null then raise exception E'\u0423\u043a\u0430\u0436\u0438\u0442\u0435 \u043c\u0435\u0441\u0442\u043e \u043f\u0440\u043e\u0432\u0435\u0434\u0435\u043d\u0438\u044f \u0440\u0430\u0431\u043e\u0442 (\u0430\u043b\u043b\u0435\u044f, \u043f\u043e\u0434\u0438\u0443\u043c, \u0431\u043e\u043a\u0441)'; end if;
  perform public.assert_clean_text(v_place, E'\u0412 \u043c\u0435\u0441\u0442\u0435 \u043f\u0440\u043e\u0432\u0435\u0434\u0435\u043d\u0438\u044f \u0440\u0430\u0431\u043e\u0442');
  v_mat := nullif(trim(regexp_replace(coalesce(p_materials, ''), '\s+', ' ', 'g')), '');
  if length(coalesce(v_mat, '')) > 300 then raise exception E'\u041c\u0430\u0442\u0435\u0440\u0438\u0430\u043b\u044b: \u0434\u043e 300 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
  perform public.assert_clean_text(v_mat, E'\u0412 \u043c\u0430\u0442\u0435\u0440\u0438\u0430\u043b\u0430\u0445');
  -- фото: обязательно 1–3, загружены приложением в папку вызывающего (как у всех)
  if coalesce(jsonb_array_length(p_photos), 0) < 1 then raise exception E'\u0414\u043e\u0431\u0430\u0432\u044c\u0442\u0435 \u0444\u043e\u0442\u043e (\u043c\u0438\u043d\u0438\u043c\u0443\u043c 1)'; end if;
  if jsonb_array_length(p_photos) > 3 then raise exception E'\u041d\u0435 \u0431\u043e\u043b\u044c\u0448\u0435 3 \u0444\u043e\u0442\u043e'; end if;
  v_folder := auth.uid()::text || '/';
  for ph in select * from jsonb_array_elements(p_photos) loop
    if coalesce(ph ->> 'path', '') !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$'
       or coalesce(ph ->> 'thumb_path', '') !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}_t\.jpg$'
       or left(ph ->> 'path', length(v_folder)) <> v_folder
       or left(ph ->> 'thumb_path', length(v_folder)) <> v_folder then
      raise exception E'\u0424\u043e\u0442\u043e \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u043e' using errcode = '42501';
    end if;
    if v_has_storage then
      execute 'select exists (select 1 from storage.objects where bucket_id = ''work-photos'' and name = $1)'
        into v_found using ph ->> 'path';
      if not v_found then raise exception E'\u0424\u043e\u0442\u043e \u0435\u0449\u0451 \u043d\u0435 \u0437\u0430\u0433\u0440\u0443\u0436\u0435\u043d\u043e, \u043d\u0430\u0436\u043c\u0438\u0442\u0435 \u00ab\u041f\u043e\u0432\u0442\u043e\u0440\u0438\u0442\u044c\u00bb'; end if;
    end if;
  end loop;
  select coalesce(store_id, public.default_store_id()) into v_store from employees where id = me;
  v_number := nextval('public.manual_request_seq')::text;
  insert into requests (number, source, store_id, operation, subject, description, registered_at, created_by,
                        status, priority, due_at, department_id, place, materials, urgent_reason, safety, last_activity_at)
  values (v_number, 'initiator', v_store, v_cat, v_desc, null,
          (now() at time zone public.app_timezone()), me, 'waiting',
          case when p_urgent then 1 else 3 end,
          p_due::timestamp, v_dept, v_place, v_mat, null,
          coalesce(p_safety, false), now())
  returning id into v_id;
  v_n := 0;
  for ph in select * from jsonb_array_elements(p_photos) loop
    v_n := v_n + 1;
    insert into extra_photos (owner_kind, owner_id, position, path, thumb_path, width, height, size_bytes, uploaded_by)
    values ('request', v_id, v_n, ph ->> 'path', ph ->> 'thumb_path',
            nullif(ph ->> 'width', '')::int, nullif(ph ->> 'height', '')::int, nullif(ph ->> 'size_bytes', '')::int, me)
    on conflict (path) do nothing;
    delete from photo_trash where path in (ph ->> 'path', ph ->> 'thumb_path');
  end loop;
  insert into request_events (request_id, kind, author_id, to_status, comment)
  values (v_id, 'create', me, 'waiting', E'\u0417\u0430\u044f\u0432\u043a\u0430 \u2116 ' || v_number);
  return jsonb_build_object('id', v_id, 'number', v_number);
end $$;
revoke all on function public.create_initiator_request(text, text, smallint, text, date, boolean, text, text, jsonb, boolean) from public, anon;
grant execute on function public.create_initiator_request(text, text, smallint, text, date, boolean, text, text, jsonb, boolean) to authenticated;
notify pgrst, 'reload schema';
