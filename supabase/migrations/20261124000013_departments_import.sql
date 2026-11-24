-- Добавить отделы из CSV 23.11 (решение заказчика: импорт сотрудников).
-- sort продолжается после существующих (max был 20), по убыванию численности.
-- Три имени длиннее 40 символов (до 62) - ослабляем лимит departments_name_check до 64.
ALTER TABLE departments DROP CONSTRAINT departments_name_check;
ALTER TABLE departments ADD CONSTRAINT departments_name_check
  CHECK ((length(TRIM(BOTH FROM name)) >= 1) AND (length(TRIM(BOTH FROM name)) <= 64));
