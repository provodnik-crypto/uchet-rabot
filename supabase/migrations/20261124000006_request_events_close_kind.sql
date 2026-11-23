-- Исправление (24.11.2026): заявка № 113 не закрывалась МВСО с ошибкой «Не удалось выполнить действие».
-- Причина: миграция 20261124000002_close_reason.sql научила set_request_open писать в ленту событие
-- kind 'close', но ограничение request_events_kind_check этого типа не разрешало — любой вызов падал
-- с 23514 (check constraint), клиент показывал общую ошибку. Воспроизведено и проверено 24.11.
-- Расширяем список разрешённых типов, добавляя 'close'. Клиент тип 'close' уже знает («Закрыл заявку»).
-- Откат: supabase/rollback/20261124000006_request_events_close_kind_down.sql

alter table public.request_events drop constraint request_events_kind_check;
alter table public.request_events add constraint request_events_kind_check
  check (kind = any (array[
    'take'::text, 'refuse'::text, 'send'::text, 'accept'::text, 'return'::text, 'priority'::text,
    'assign'::text, 'responsible'::text, 'contractor'::text, 'plan'::text, 'migrate'::text,
    'comment'::text, 'create'::text, 'pause_request'::text, 'pause'::text, 'pause_reject'::text,
    'resume'::text, 'close'::text
  ]));
