-- Откат 20261124000018_cleanup_departments.sql: вернуть отделы и тестового сотрудника.

UPDATE departments SET is_active = true WHERE id IN (8, 12, 13, 21, 27, 29, 30, 31);

UPDATE employees SET department_id = 13 WHERE id = 50;
