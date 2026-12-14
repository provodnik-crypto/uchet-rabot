-- manager_employee_report v2: в комментариях инициаторов видно, кто ставил оценку (rater).
-- employee_id в request_ratings — оценённый мастер (см. 20261214000003); автор оценки — requests.created_by.
-- Откат: supabase/rollback/20261214000004_manager_employee_report_down.sql

create or replace function public.manager_employee_report(p_employee bigint, p_from date, p_to date)
 returns jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v jsonb;
begin
  perform public.require_manager();
  if not exists (select 1 from public.employees e where e.id = p_employee) then
    raise exception E'\u0421\u043e\u0442\u0440\u0443\u0434\u043d\u0438\u043a \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d';
  end if;
  select jsonb_build_object(
    'name', emp.display_name,
    'total_kop', m.total_kop, 'entries', m.entries, 'shifts', m.shifts, 'requests', m.requests,
    'rating', rt.rating, 'rating_count', rt.rating_count,
    'comments', coalesce((select jsonb_agg(jsonb_build_object(
                  E'request_id', rr.request_id, E'number', r.number, E'subject', r.operation,
                  E'score', rr.score, E'comment', rr.comment, E'on_date', rr.created_at::date,
                  E'rater', cr.display_name)
                  order by rr.created_at desc)
                from public.request_ratings rr join public.requests r on r.id = rr.request_id
                left join public.employees cr on cr.id = r.created_by
                where rr.employee_id = p_employee and rr.created_at::date between p_from and p_to), E'[]'::jsonb))
  into v
  from (select coalesce(sum(pm.share_kop), 0)::bigint as total_kop,
               count(distinct e.id)::int as entries,
               count(distinct s.id)::int as shifts,
               count(distinct e.request_id)::int as requests
          from public.performer_money pm
          join public.work_entries e on e.id = pm.entry_id and e.status = 'priced'
          join public.shifts s on s.id = e.shift_id
          where s.work_date between p_from and p_to and pm.employee_id = p_employee) m,
       (select (select round(avg(rr.score)::numeric, 1) from public.request_ratings rr
                where rr.employee_id = p_employee and rr.created_at::date between p_from and p_to) as rating,
               (select count(*) from public.request_ratings rr
                where rr.employee_id = p_employee and rr.created_at::date between p_from and p_to) as rating_count) rt,
       (select e.display_name from public.employees e where e.id = p_employee) emp;
  return v;
end $function$
