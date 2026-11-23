-- 20261124000008: новый статус заявки «Отменена» (cancelled) — 23.11.2026.
-- Обсуждение с заказчиком: «закрыть» из «На проверке» принимает работы (20261124000007), но если
-- работы добавлены по ошибке, их нельзя было не засчитать мастерам. Теперь МВСО может ОТМЕНИТЬ
-- заявку (cancel_request): status='cancelled', is_open=false, мастер снимается, работы
-- awaiting/pending -> rejected (в итог и зарплату не входят), событие kind 'cancel' с причиной.
-- Отменённую заявку открыть снова нельзя (set_request_open p_open=true -> ошибка).
-- «Принятую» отменить нельзя (работы уже засчитаны и вошли в суммы).
-- Свою заявку «Ожидает» инициатор отменял и раньше (cancel_initiator_request) — теперь она тоже
-- получает статус 'cancelled' и событие kind 'cancel' вместо служебного комментария.
-- Инициатору отменённая заявка отдаётся со статусом 'cancelled' («Отменена»), причина — в
-- close_comment (лента kinds 'cancel'/'close').
-- Ограничение requests_responsible_status не тронуто: для cancelled responsible_id обязан быть NULL
-- (как у waiting) — существующая проверка это уже требует.
-- Только добавляет: столбец status получает новое значение 'cancelled', лента — kind 'cancel'.
-- Откат: supabase/rollback/20261124000008_cancel_status_down.sql

-- ---------- Статус 'cancelled' ----------
alter table public.requests drop constraint requests_status_check;
alter table public.requests add constraint requests_status_check
  check (status = any (array['waiting', 'in_work', 'review', 'accepted', 'contractor', 'paused', 'cancelled']));

-- ---------- Лента: событие 'cancel' ----------
alter table public.request_events drop constraint request_events_kind_check;
alter table public.request_events add constraint request_events_kind_check
  check (kind = any (array['take', 'refuse', 'send', 'accept', 'return', 'priority', 'assign',
                            'responsible', 'contractor', 'plan', 'migrate', 'comment', 'create',
                            'pause_request', 'pause', 'pause_reject', 'resume', 'close', 'cancel']));

-- ---------- МВСО отменяет заявку ----------
create function public.cancel_request(p_id bigint, p_comment text default null)
returns void
language plpgsql security definer set search_path = public as $$
declare
  r requests;
  v_resp bigint;
begin
  perform public.require_manager();
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u0430'; end if;
  if not r.is_open then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430 \u0443\u0436\u0435 \u0437\u0430\u043A\u0440\u044B\u0442\u0430'; end if;
  if r.status = 'accepted' then
    raise exception E'\u041F\u0440\u0438\u043D\u044F\u0442\u0443\u044E \u0437\u0430\u044F\u0432\u043A\u0443 \u043E\u0442\u043C\u0435\u043D\u0438\u0442\u044C \u043D\u0435\u043B\u044C\u0437\u044F \u2014 \u0440\u0430\u0431\u043E\u0442\u044B \u0443\u0436\u0435 \u0437\u0430\u0441\u0447\u0438\u0442\u0430\u043D\u044B \u043C\u0430\u0441\u0442\u0435\u0440\u0430\u043C';
  end if;
  if coalesce(trim(p_comment), '') = '' then
    raise exception E'\u0423\u043A\u0430\u0436\u0438\u0442\u0435 \u043F\u0440\u0438\u0447\u0438\u043D\u0443 \u043E\u0442\u043C\u0435\u043D\u044B';
  end if;
  v_resp := r.responsible_id;
  update requests set status = 'cancelled', is_open = false, closed_at = now(), closed_by = public.current_employee_id(),
                      responsible_id = null, taken_at = null, returned_comment = null, hold_reason = null, hold_for = null,
                      paused_at = null, pause_request = null, pause_requested_at = null, last_activity_at = now()
  where id = p_id;
  delete from request_members where request_id = p_id;
  update work_entries set status = 'rejected', reject_comment = E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043E\u0442\u043C\u0435\u043D\u0435\u043D\u0430'
    where request_id = p_id and status in ('awaiting', 'pending');
  if r.status = 'in_work' then perform public.resume_next(v_resp); end if;
  perform public.log_request_event(p_id, 'cancel', r.status, 'cancelled', trim(p_comment));
end $$;
revoke all on function public.cancel_request(bigint, text) from public, anon, authenticated;
grant execute on function public.cancel_request(bigint, text) to authenticated;

-- ---------- «Открыть снова» для отменённой запрещаем ----------
create or replace function public.set_request_open(p_id bigint, p_open boolean, p_comment text default null)
returns void
language plpgsql security definer set search_path = public as $$
declare r requests;
begin
  perform public.require_manager();
  select * into r from requests where id = p_id for update;
  if r.id is null then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u0430'; end if;
  if not p_open then
    if r.is_open then
      if r.status <> 'accepted' and coalesce(trim(p_comment), '') = '' then
        raise exception E'\u0423\u043A\u0430\u0436\u0438\u0442\u0435 \u043F\u0440\u0438\u0447\u0438\u043D\u0443 \u0437\u0430\u043A\u0440\u044B\u0442\u0438\u044F';
      end if;
      perform public.close_request_core(p_id);
      if r.status <> 'accepted' then
        perform public.log_request_event(p_id, 'close', r.status, r.status, trim(p_comment));
      end if;
    end if;
    return;
  end if;
  if r.status = 'cancelled' then
    raise exception E'\u041E\u0442\u043C\u0435\u043D\u0451\u043D\u043D\u0443\u044E \u0437\u0430\u044F\u0432\u043A\u0443 \u043E\u0442\u043A\u0440\u044B\u0442\u044C \u0441\u043D\u043E\u0432\u0430 \u043D\u0435\u043B\u044C\u0437\u044F';
  end if;
  if not r.is_open and r.status = 'in_work' then
    perform 1 from employees where id = r.responsible_id for update;
    if (public.active_request_of(r.responsible_id, p_id)).id is not null then
      update requests set status = 'paused', hold_reason = 'pause', paused_at = now(), pause_request = null, pause_requested_at = null
      where id = p_id;
    end if;
  end if;
  update requests set is_open = true, closed_at = null, closed_by = null where id = p_id;
end $$;
revoke all on function public.set_request_open(bigint, boolean, text) from public, anon, authenticated;
grant execute on function public.set_request_open(bigint, boolean, text) to authenticated;

-- ---------- Инициатору отменённая заявка — «Отменена» ----------
create or replace function public.initiator_requests(p_scope text, p_history boolean default false)
returns table (
  id bigint, number text, subject text, operation text, status text, priority smallint,
  place text, due_date date, materials text, urgent_reason text, created_at timestamp without time zone,
  creator_name text, master_name text, department_name text, can_cancel boolean
)
language plpgsql stable security definer set search_path = public as $$
declare
  me bigint := public.current_initiator_id();
  v_store smallint;
begin
  if me is null then raise exception E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430' using errcode = '42501'; end if;
  if p_history then
    -- отработанные: выполненные, закрытые и отменённые; свежие сверху;
    -- закрытая показывается как 'closed', отменённая — 'cancelled'
    select coalesce(store_id, public.default_store_id()) into v_store from employees e where e.id = me;
    return query
      select r.id, r.number, r.subject, r.operation,
             case when r.is_open then r.status when r.status = 'cancelled' then 'cancelled' else 'closed' end, r.priority,
             r.place, r.due_at::date, r.materials, r.urgent_reason,
             r.registered_at, cr.display_name, m.display_name, d.name,
             false
      from requests r
      left join employees cr on cr.id = r.created_by
      left join employees m on m.id = r.assignee_id
      left join departments d on d.id = r.department_id
      where ((not r.is_open) or r.status = 'accepted')
        and case when p_scope = 'my' then r.created_by = me
                 when p_scope = 'department' then r.department_id is not null
                      and r.department_id = (select e.department_id from employees e where e.id = me)
                 else r.store_id = v_store end
      order by r.registered_at desc, r.id desc;
  else
    -- актуальные: только незакрытые и не выполненные
    return query
      select r.id, r.number, r.subject, r.operation,
             case when r.is_open then r.status when r.status = 'cancelled' then 'cancelled' else 'closed' end, r.priority,
             r.place, r.due_at::date, r.materials, r.urgent_reason,
             r.registered_at, cr.display_name, m.display_name, d.name,
             r.is_open and r.status = 'waiting'
      from requests r
      left join employees cr on cr.id = r.created_by
      left join employees m on m.id = r.assignee_id
      left join departments d on d.id = r.department_id
      where r.is_open and r.status <> 'accepted'
        and case when p_scope = 'department'
                 then r.department_id is not null
                      and r.department_id = (select e.department_id from employees e where e.id = me)
                 else r.created_by = me end
      order by r.registered_at asc, r.id asc;
  end if;
end $$;
revoke all on function public.initiator_requests(text, boolean) from public, anon;
grant execute on function public.initiator_requests(text, boolean) to authenticated;

create or replace function public.initiator_request_card(p_id bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me bigint := public.current_initiator_id();
begin
  if me is null then raise exception E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430' using errcode = '42501'; end if;
  return (
    select jsonb_build_object(
      'id', r.id, 'number', r.number, 'subject', r.subject, 'operation', r.operation,
      'status', case when r.is_open then r.status when r.status = 'cancelled' then 'cancelled' else 'closed' end,
      'priority', r.priority, 'place', r.place, 'materials', r.materials,
      'urgent_reason', r.urgent_reason, 'due_at', r.due_at, 'registered_at', r.registered_at,
      'creator_name', cr.display_name, 'master_name', m.display_name, 'department_name', d.name,
      'is_mine', r.created_by = me,
      'close_comment', (select e.comment from request_events e
                        where e.request_id = r.id and e.kind in ('cancel', 'close') order by e.id desc limit 1),
      'can_cancel', r.is_open and r.status = 'waiting' and r.created_by = me,
      'photos', coalesce((select jsonb_agg(jsonb_build_object('path', x.path, 'thumb_path', x.thumb_path) order by x.position)
                          from extra_photos x where x.owner_kind = 'request' and x.owner_id = r.id), '[]'::jsonb))
    from requests r
    left join employees cr on cr.id = r.created_by
    left join employees m on m.id = r.assignee_id
    left join departments d on d.id = r.department_id
    where r.id = p_id
      and (r.created_by = me
           or exists (select 1 from employees e where e.id = me and e.department_id is not null
                      and r.department_id = e.department_id)));
end $$;
revoke all on function public.initiator_request_card(bigint) from public, anon;
grant execute on function public.initiator_request_card(bigint) to authenticated;

-- ---------- Отмена своей заявки инициатором = статус 'cancelled' ----------
create or replace function public.cancel_initiator_request(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  me bigint := public.current_initiator_id();
  r requests;
begin
  if me is null then raise exception E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430' using errcode = '42501'; end if;
  select * into r from requests where id = p_id for update;
  if not found then raise exception E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u0430'; end if;
  if r.created_by <> me then raise exception E'\u041E\u0442\u043C\u0435\u043D\u0438\u0442\u044C \u043C\u043E\u0436\u043D\u043E \u0442\u043E\u043B\u044C\u043A\u043E \u0441\u0432\u043E\u044E \u0437\u0430\u044F\u0432\u043A\u0443' using errcode = '42501'; end if;
  if not (r.is_open and r.status = 'waiting') then
    raise exception E'\u0417\u0430\u044F\u0432\u043A\u0443 \u0443\u0436\u0435 \u0432\u0437\u044F\u043B\u0438 \u0432 \u0440\u0430\u0431\u043E\u0442\u0443 \u2014 \u043E\u0431 \u043E\u0442\u043C\u0435\u043D\u0435 \u043F\u043E\u043F\u0440\u043E\u0441\u0438\u0442\u0435 \u041C\u0412\u0421\u041E';
  end if;
  update requests set status = 'cancelled', is_open = false, closed_at = now(), closed_by = me, last_activity_at = now() where id = r.id;
  insert into request_events (request_id, kind, author_id, comment)
  values (r.id, 'cancel', me, E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043E\u0442\u043C\u0435\u043D\u0435\u043D\u0430 \u0441\u043E\u0437\u0434\u0430\u0442\u0435\u043B\u0435\u043C');
end $$;
revoke all on function public.cancel_initiator_request(bigint) from public, anon;
grant execute on function public.cancel_initiator_request(bigint) to authenticated;
