-- 2026-11-24 11: request_row снова работает: list_requests стала 6-арг (+safety), а request_row
-- звал старую 3-арг перегрузку — любая карточка МВСО без снимка из списка (из уведомления) падала в ошибку.
-- Возвращаем те же колонки + safety, вызов остаётся по имени (q, p_limit, p_status).
-- Тип возврата меняется (safety) — сначала drop.
drop function if exists public.request_row(bigint);
create or replace function public.request_row(p_id bigint)
returns table(id bigint, number text, subject text, entries bigint, last_work_date date, plan_minutes integer, spent_minutes integer, state text, carries integer, since date, source text, service text, operation text, description text, itsm_status text, registered_at timestamp without time zone, requester text, is_open boolean, assignee_id bigint, assignee_name text, to_contractor boolean, status text, priority smallint, responsible_id bigint, responsible_name text, taken_at timestamp with time zone, last_activity_at timestamp with time zone, returned_comment text, unread integer, stale_days integer, due_at timestamp without time zone, hold_reason text, hold_number text, pause_request text, pause_requested_at timestamp with time zone, work_days integer, safety boolean)
language sql
stable
security definer
set search_path to public
as $function$
  select x.* from public.requests rr cross join lateral public.list_requests(rr.number, 100000, 'all') x
  where rr.id = p_id and x.id = p_id
$function$;

grant execute on function public.request_row(bigint) to authenticated, service_role;
