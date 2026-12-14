-- manager_team_rating: рейтинг команды магазина за произвольный период (чёрная плашка в «Сводке»).
-- Тот же охват, что у manager_rating_summary (по магазину текущего МВСО), но с датами периода.
-- Откат: supabase/rollback/20261214000004_manager_employee_report_down.sql (удаляет обе новые функции).

create or replace function public.manager_team_rating(p_from date, p_to date)
 returns jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v jsonb;
begin
  perform public.require_manager();
  select jsonb_build_object(
    'count', coalesce(c.cnt, 0),
    'avg', case when coalesce(c.cnt, 0) > 0 then round(c.avg_score::numeric, 1) end,
    'fives', coalesce(c.f5, 0), 'fours', coalesce(c.f4, 0), 'threes', coalesce(c.f3, 0),
    'twos', coalesce(c.f2, 0), 'ones', coalesce(c.f1, 0))
  into v
  from (select count(*) as cnt, avg(score) as avg_score,
               count(*) filter (where score = 5) as f5, count(*) filter (where score = 4) as f4,
               count(*) filter (where score = 3) as f3, count(*) filter (where score = 2) as f2,
               count(*) filter (where score = 1) as f1
          from public.request_ratings rr
          where rr.created_at::date between p_from and p_to
            and exists (select 1 from public.requests rq
                        where rq.id = rr.request_id and rq.store_id = public.current_store_id())) c;
  return v;
end $function$
