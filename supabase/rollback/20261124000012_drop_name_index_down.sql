-- Откат 20261124000012: вернуть уникальный индекс имён.
-- Выполнится только если дублей имён среди активных больше нет
-- (при откате после импорта их нужно предварительно разрулить — сменить имена/деактивировать).
CREATE UNIQUE INDEX IF NOT EXISTS employees_display_name_active_uq
  ON public.employees USING btree (lower(display_name)) WHERE is_active;
