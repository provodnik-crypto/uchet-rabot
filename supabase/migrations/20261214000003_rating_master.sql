-- rating fix: request_ratings.employee_id = rated master (was initiator); backfill existing rows
-- (per-master rating in report_by_employee searches employee_id = master, so it was always empty)

CREATE OR REPLACE FUNCTION public.submit_initiator_rating(p_request_id bigint, p_score smallint, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me bigint := public.current_initiator_id();
  r requests;
  v_comment text;
begin
  perform public.assert_request_store(p_request_id);
  if me is null then raise exception E'\u041d\u0435\u0442 \u0434\u043e\u0441\u0442\u0443\u043f\u0430' using errcode = '42501'; end if;
  select * into r from requests where id = p_request_id;
  if not found then raise exception E'\u0417\u0430\u044f\u0432\u043a\u0430 \u043d\u0435 \u043d\u0430\u0439\u0434\u0435\u043d\u0430'; end if;
  if r.created_by <> me then raise exception E'\u041e\u0446\u0435\u043d\u0438\u0442\u044c \u043c\u043e\u0436\u043d\u043e \u0442\u043e\u043b\u044c\u043a\u043e \u0441\u0432\u043e\u044e \u0437\u0430\u044f\u0432\u043a\u0443' using errcode = '42501'; end if;
  if r.status <> 'accepted' then raise exception E'\u041e\u0446\u0435\u043d\u0438\u0442\u044c \u043c\u043e\u0436\u043d\u043e \u0432\u044b\u043f\u043e\u043b\u043d\u0435\u043d\u043d\u0443\u044e \u0437\u0430\u044f\u0432\u043a\u0443'; end if;
  if exists (select 1 from request_ratings where request_id = r.id) then
    raise exception E'\u042d\u0442\u0430 \u0437\u0430\u044f\u0432\u043a\u0430 \u0443\u0436\u0435 \u043e\u0446\u0435\u043d\u0435\u043d\u0430';
  end if;
  if coalesce(p_score, 0) not between 1 and 5 then raise exception E'\u041f\u043e\u0441\u0442\u0430\u0432\u044c\u0442\u0435 \u043e\u0446\u0435\u043d\u043a\u0443 \u043e\u0442 1 \u0434\u043e 5'; end if;
  v_comment := nullif(trim(regexp_replace(coalesce(p_comment, ''), '\s+', ' ', 'g')), '');
  -- низкая оценка (1–3): без объяснения нельзя — руководителю важно знать, что пошло не так
  if p_score <= 3 and v_comment is null then raise exception E'\u0420\u0430\u0441\u0441\u043a\u0430\u0436\u0438\u0442\u0435, \u0447\u0442\u043e \u043f\u043e\u0448\u043b\u043e \u043d\u0435 \u0442\u0430\u043a'; end if;
  if length(coalesce(v_comment, '')) > 300 then raise exception E'\u0421\u043b\u0438\u0448\u043a\u043e\u043c \u0434\u043b\u0438\u043d\u043d\u043e: \u0434\u043e 300 \u0437\u043d\u0430\u043a\u043e\u0432'; end if;
  perform public.assert_clean_text(v_comment, E'\u0412 \u043a\u043e\u043c\u043c\u0435\u043d\u0442\u0430\u0440\u0438\u0438');
  if coalesce(r.responsible_id, r.assignee_id) is null then
    raise exception E'\u0423 \u0437\u0430\u044f\u0432\u043a\u0438 \u043d\u0435\u0442 \u043c\u0430\u0441\u0442\u0435\u0440\u0430 — \u043e\u0446\u0435\u043d\u043a\u0443 \u043d\u0435\u043a\u043e\u043c\u0443 \u0437\u0430\u0441\u0447\u0438\u0442\u0430\u0442\u044c';
  end if;
  insert into request_ratings (request_id, employee_id, score, comment)
  values (r.id, coalesce(r.responsible_id, r.assignee_id), p_score, v_comment);
end $function$
;

-- backfill: 22 оценки, поставленные до правки, засчитать ответственным мастерам
update public.request_ratings rr
set employee_id = coalesce(r.responsible_id, r.assignee_id)
from public.requests r
where r.id = rr.request_id
  and coalesce(r.responsible_id, r.assignee_id) is not null
  and rr.employee_id <> coalesce(r.responsible_id, r.assignee_id);
