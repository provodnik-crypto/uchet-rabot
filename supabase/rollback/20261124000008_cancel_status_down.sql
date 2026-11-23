-- Откат 20261124000008_cancel_status.sql: убирает статус 'cancelled' и событие 'cancel'.
-- Данные: отменённые заявки становятся 'waiting' (как выглядела отмена до 20261124000008 —
-- закрытая заявка со старым статусом); rejected-работы после отмены НЕ возвращаются
-- (обратно awaiting/pending их ставить нельзя — это меняло бы уже опубликованные итоги).
-- Возвращает прежние версии set_request_open, initiator_requests, initiator_request_card,
-- cancel_initiator_request и убирает cancel_request.
-- Кириллица — ASCII-эскейпами, как в прямой миграции.

-- ---------- Данные: отменённые -> закрытые в состоянии waiting ----------
UPDATE public.requests SET status = 'waiting' WHERE status = 'cancelled';

-- ---------- Статус без 'cancelled' ----------
ALTER TABLE public.requests DROP CONSTRAINT requests_status_check;
ALTER TABLE public.requests ADD CONSTRAINT requests_status_check
  CHECK (status = ANY (ARRAY['waiting', 'in_work', 'review', 'accepted', 'contractor', 'paused']));

-- ---------- Лента без 'cancel' ----------
ALTER TABLE public.request_events DROP CONSTRAINT request_events_kind_check;
ALTER TABLE public.request_events ADD CONSTRAINT request_events_kind_check
  CHECK (kind = ANY (ARRAY['take', 'refuse', 'send', 'accept', 'return', 'priority', 'assign',
                            'responsible', 'contractor', 'plan', 'migrate', 'comment', 'create',
                            'pause_request', 'pause', 'pause_reject', 'resume', 'close']));

DROP FUNCTION IF EXISTS public.cancel_request(bigint, text);

-- ---------- set_request_open: прежняя версия (отменённых заявок больше нет) ----------
CREATE OR REPLACE FUNCTION public.set_request_open(p_id bigint, p_open boolean, p_comment text default null)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r requests;
BEGIN
  PERFORM public.require_manager();
  SELECT * INTO r FROM requests WHERE id = p_id FOR UPDATE;
  IF r.id IS NULL THEN RAISE EXCEPTION E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u0430'; END IF;
  IF NOT p_open THEN
    IF r.is_open THEN
      IF r.status <> 'accepted' AND coalesce(trim(p_comment), '') = '' THEN
        RAISE EXCEPTION E'\u0423\u043A\u0430\u0436\u0438\u0442\u0435 \u043F\u0440\u0438\u0447\u0438\u043D\u0443 \u0437\u0430\u043A\u0440\u044B\u0442\u0438\u044F';
      END IF;
      PERFORM public.close_request_core(p_id);
      IF r.status <> 'accepted' THEN
        PERFORM public.log_request_event(p_id, 'close', r.status, r.status, trim(p_comment));
      END IF;
    END IF;
    RETURN;
  END IF;
  IF NOT r.is_open AND r.status = 'in_work' THEN
    PERFORM 1 FROM employees WHERE id = r.responsible_id FOR UPDATE;
    IF (public.active_request_of(r.responsible_id, p_id)).id IS NOT NULL THEN
      UPDATE requests SET status = 'paused', hold_reason = 'pause', paused_at = now(), pause_request = NULL, pause_requested_at = NULL
      WHERE id = p_id;
    END IF;
  END IF;
  UPDATE requests SET is_open = true, closed_at = NULL, closed_by = NULL WHERE id = p_id;
END $$;
REVOKE ALL ON FUNCTION public.set_request_open(bigint, boolean, text) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_request_open(bigint, boolean, text) TO authenticated;

-- ---------- initiator_requests: прежняя версия ----------
CREATE OR REPLACE FUNCTION public.initiator_requests(p_scope text, p_history boolean default false)
RETURNS table (
  id bigint, number text, subject text, operation text, status text, priority smallint,
  place text, due_date date, materials text, urgent_reason text, created_at timestamp without time zone,
  creator_name text, master_name text, department_name text, can_cancel boolean
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  me bigint := public.current_initiator_id();
  v_store smallint;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430' USING errcode = '42501'; END IF;
  IF p_history THEN
    SELECT coalesce(store_id, public.default_store_id()) INTO v_store FROM employees e WHERE e.id = me;
    RETURN QUERY
      SELECT r.id, r.number, r.subject, r.operation,
             CASE WHEN r.is_open THEN r.status ELSE 'closed' END, r.priority,
             r.place, r.due_at::date, r.materials, r.urgent_reason,
             r.registered_at, cr.display_name, m.display_name, d.name,
             false
      FROM requests r
      LEFT JOIN employees cr ON cr.id = r.created_by
      LEFT JOIN employees m ON m.id = r.assignee_id
      LEFT JOIN departments d ON d.id = r.department_id
      WHERE ((NOT r.is_open) OR r.status = 'accepted')
        AND CASE WHEN p_scope = 'my' THEN r.created_by = me
                 WHEN p_scope = 'department' THEN r.department_id IS NOT NULL
                      AND r.department_id = (SELECT e.department_id FROM employees e WHERE e.id = me)
                 ELSE r.store_id = v_store END
      ORDER BY r.registered_at DESC, r.id DESC;
  ELSE
    RETURN QUERY
      SELECT r.id, r.number, r.subject, r.operation,
             CASE WHEN r.is_open THEN r.status ELSE 'closed' END, r.priority,
             r.place, r.due_at::date, r.materials, r.urgent_reason,
             r.registered_at, cr.display_name, m.display_name, d.name,
             r.is_open AND r.status = 'waiting'
      FROM requests r
      LEFT JOIN employees cr ON cr.id = r.created_by
      LEFT JOIN employees m ON m.id = r.assignee_id
      LEFT JOIN departments d ON d.id = r.department_id
      WHERE r.is_open AND r.status <> 'accepted'
        AND CASE WHEN p_scope = 'department'
                 THEN r.department_id IS NOT NULL
                      AND r.department_id = (SELECT e.department_id FROM employees e WHERE e.id = me)
                 ELSE r.created_by = me END
      ORDER BY r.registered_at ASC, r.id ASC;
  END IF;
END $$;
REVOKE ALL ON FUNCTION public.initiator_requests(text, boolean) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.initiator_requests(text, boolean) TO authenticated;

-- ---------- initiator_request_card: прежняя версия ----------
CREATE OR REPLACE FUNCTION public.initiator_request_card(p_id bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE me bigint := public.current_initiator_id();
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430' USING errcode = '42501'; END IF;
  RETURN (
    SELECT jsonb_build_object(
      'id', r.id, 'number', r.number, 'subject', r.subject, 'operation', r.operation,
      'status', CASE WHEN r.is_open THEN r.status ELSE 'closed' END,
      'priority', r.priority, 'place', r.place, 'materials', r.materials,
      'urgent_reason', r.urgent_reason, 'due_at', r.due_at, 'registered_at', r.registered_at,
      'creator_name', cr.display_name, 'master_name', m.display_name, 'department_name', d.name,
      'is_mine', r.created_by = me,
      'close_comment', (SELECT e.comment FROM request_events e
                        WHERE e.request_id = r.id AND e.kind = 'close' ORDER BY e.id DESC LIMIT 1),
      'can_cancel', r.is_open AND r.status = 'waiting' AND r.created_by = me,
      'photos', coalesce((SELECT jsonb_agg(jsonb_build_object('path', x.path, 'thumb_path', x.thumb_path) ORDER BY x.position)
                          FROM extra_photos x WHERE x.owner_kind = 'request' AND x.owner_id = r.id), '[]'::jsonb))
    FROM requests r
    LEFT JOIN employees cr ON cr.id = r.created_by
    LEFT JOIN employees m ON m.id = r.assignee_id
    LEFT JOIN departments d ON d.id = r.department_id
    WHERE r.id = p_id
      AND (r.created_by = me
           OR EXISTS (SELECT 1 FROM employees e WHERE e.id = me AND e.department_id IS NOT NULL
                      AND r.department_id = e.department_id)));
END $$;
REVOKE ALL ON FUNCTION public.initiator_request_card(bigint) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.initiator_request_card(bigint) TO authenticated;

-- ---------- cancel_initiator_request: прежняя версия (без смены статуса) ----------
CREATE OR REPLACE FUNCTION public.cancel_initiator_request(p_id bigint) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  me bigint := public.current_initiator_id();
  r requests;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430' USING errcode = '42501'; END IF;
  SELECT * INTO r FROM requests WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u0430'; END IF;
  IF r.created_by <> me THEN RAISE EXCEPTION E'\u041E\u0442\u043C\u0435\u043D\u0438\u0442\u044C \u043C\u043E\u0436\u043D\u043E \u0442\u043E\u043B\u044C\u043A\u043E \u0441\u0432\u043E\u044E \u0437\u0430\u044F\u0432\u043A\u0443' USING errcode = '42501'; END IF;
  IF NOT (r.is_open AND r.status = 'waiting') THEN
    RAISE EXCEPTION E'\u0417\u0430\u044F\u0432\u043A\u0443 \u0443\u0436\u0435 \u0432\u0437\u044F\u043B\u0438 \u0432 \u0440\u0430\u0431\u043E\u0442\u0443 \u2014 \u043E\u0431 \u043E\u0442\u043C\u0435\u043D\u0435 \u043F\u043E\u043F\u0440\u043E\u0441\u0438\u0442\u0435 \u041C\u0412\u0421\u041E';
  END IF;
  UPDATE requests SET is_open = false, closed_at = now(), closed_by = me, last_activity_at = now() WHERE id = r.id;
  INSERT INTO request_events (request_id, kind, author_id, comment)
  VALUES (r.id, 'comment', me, E'\u0417\u0430\u044F\u0432\u043A\u0430 \u043E\u0442\u043C\u0435\u043D\u0435\u043D\u0430 \u0441\u043E\u0437\u0434\u0430\u0442\u0435\u043B\u0435\u043C');
END $$;
REVOKE ALL ON FUNCTION public.cancel_initiator_request(bigint) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.cancel_initiator_request(bigint) TO authenticated;
