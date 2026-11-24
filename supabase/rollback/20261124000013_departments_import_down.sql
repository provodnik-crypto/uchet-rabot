-- Откат 20261124000013: удалить добавленные отделы (сначала вернуть людей в отдел по умолчанию),
-- вернуть прежний лимит длины имени 40.
UPDATE employees SET department_id = (SELECT id FROM departments WHERE is_default AND is_active LIMIT 1)
WHERE department_id IN (SELECT id FROM departments WHERE is_default = false AND normalize_search(name) IN (
));
DELETE FROM departments WHERE is_default = false AND normalize_search(name) IN (
);
-- вернуть прежний лимит (только если ни одно имя не длиннее 40)
ALTER TABLE departments DROP CONSTRAINT departments_name_check;
ALTER TABLE departments ADD CONSTRAINT departments_name_check
  CHECK ((length(TRIM(BOTH FROM name)) >= 1) AND (length(TRIM(BOTH FROM name)) <= 40));
