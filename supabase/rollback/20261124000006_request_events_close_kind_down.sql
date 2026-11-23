-- Откат 20261124000006_request_events_close_kind.sql: убрать 'close' из разрешённых типов ленты.
-- ВНИМАНИЕ: после отката закрытие заявок с записью события снова начнёт падать (23514).
alter table public.request_events drop constraint request_events_kind_check;
alter table public.request_events add constraint request_events_kind_check
  check (kind = any (array[
    'take'::text, 'refuse'::text, 'send'::text, 'accept'::text, 'return'::text, 'priority'::text,
    'assign'::text, 'responsible'::text, 'contractor'::text, 'plan'::text, 'migrate'::text,
    'comment'::text, 'create'::text, 'pause_request'::text, 'pause'::text, 'pause_reject'::text,
    'resume'::text
  ]));
