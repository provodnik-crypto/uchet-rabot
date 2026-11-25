CREATE OR REPLACE FUNCTION public.bot_yandex_login(p_employee bigint)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO E'public'
AS $function$
declare v text;
begin
  if p_employee is null then return null; end if;
  select coalesce(nullif(yandex_login, E''),
                  nullif(ldap_code, E''),
                  case when login ~ E'^[0-9]{3,20}$' then login end)
    into v
  from employees
  where id = p_employee and is_active;
  return v;
end $function$;


CREATE OR REPLACE FUNCTION public.bot_on_request_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO E'public, net, vault'
AS $function$
declare
  r public.requests;
  v_to text;
  v_what text;
  v_tail text;
begin
  if new.kind not in (E'take', E'pause', E'resume', E'send', E'accept', E'close', E'cancel', E'return') then
    return null;
  end if;
  select * into r from public.requests where id = new.request_id;
  if r.id is null or r.created_by is null then return null; end if;
  if new.author_id is not null and new.author_id = r.created_by then return null; end if;
  v_to := public.bot_yandex_login(r.created_by);
  if v_to is null then return null; end if;
  v_tail := case when coalesce(new.comment, E'') = E'' then E'' else E': ' || left(new.comment, 300) end;
  v_what := case new.kind
    when E'take' then E'\u0432\u0437\u044f\u0442\u0430 \u0432 \u0440\u0430\u0431\u043e\u0442\u0443: ' || coalesce((select display_name from public.employees where id = new.author_id), E'\u043c\u0430\u0441\u0442\u0435\u0440\u043e\u043c')
    when E'pause' then E'\u043f\u0440\u0438\u043e\u0441\u0442\u0430\u043d\u043e\u0432\u043b\u0435\u043d\u0430' || v_tail
    when E'resume' then E'\u0441\u043d\u043e\u0432\u0430 \u0432 \u0440\u0430\u0431\u043e\u0442\u0435'
    when E'send' then E'\u043e\u0442\u043f\u0440\u0430\u0432\u043b\u0435\u043d\u0430 \u043d\u0430 \u043f\u0440\u043e\u0432\u0435\u0440\u043a\u0443'
    when E'accept' then E'\u0440\u0430\u0431\u043e\u0442\u044b \u043f\u0440\u0438\u043d\u044f\u0442\u044b'
    when E'close' then E'\u0437\u0430\u044f\u0432\u043a\u0430 \u0437\u0430\u043a\u0440\u044b\u0442\u0430' || v_tail
    when E'cancel' then E'\u0437\u0430\u044f\u0432\u043a\u0430 \u043e\u0442\u043c\u0435\u043d\u0435\u043d\u0430' || v_tail
    when E'return' then E'\u0432\u0435\u0440\u043d\u0443\u043b\u0438 \u043d\u0430 \u0434\u043e\u0440\u0430\u0431\u043e\u0442\u043a\u0443' || v_tail
  end;
  if v_what is null then return null; end if;
  perform public.bot_send(v_to,
    E'LM \u0441\u0435\u0440\u0432\u0438\u0441: \u0437\u0430\u044f\u0432\u043a\u0430 \u2116 ' || coalesce(r.number, r.id::text) || E' \u2014 ' || v_what);
  return null;
end $function$;

DROP TRIGGER IF EXISTS bot_request_event ON public.request_events;
CREATE TRIGGER bot_request_event
AFTER INSERT ON public.request_events
FOR EACH ROW EXECUTE FUNCTION public.bot_on_request_event();
