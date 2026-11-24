-- 24.11.2026: заполняем LDAP, должность и отдел у МВСО и мастеров из сводного CSV
-- (жалоба МВСО: «ввел лдап, меня он не нашел» — у штатных сотрудников LDAP был пуст).
-- Отдел: Администрация = id 55, Дирекция = id 48 (из импорта отделов).
-- display_name/first_name/last_initial не трогаем — триггер переименования не сработает.
-- Откат: supabase/rollback/20261124000016_fill_staff_ldap_down.sql

UPDATE employees SET ldap_code = '60264631', position = E'\u0441\u043f\u0435\u0446\u0438\u0430\u043b\u0438\u0441\u0442 \u043f\u043e \u0440\u0435\u043c\u043e\u043d\u0442\u043d\u044b\u043c \u0440\u0430\u0431\u043e\u0442\u0430\u043c', department_id = 55 WHERE id = 3 AND ldap_code IS NULL;
UPDATE employees SET ldap_code = '60286618', position = E'\u0441\u043f\u0435\u0446\u0438\u0430\u043b\u0438\u0441\u0442 \u043f\u043e \u0440\u0435\u043c\u043e\u043d\u0442\u043d\u044b\u043c \u0440\u0430\u0431\u043e\u0442\u0430\u043c', department_id = 55 WHERE id = 4 AND ldap_code IS NULL;
UPDATE employees SET ldap_code = '60286867', position = E'\u0441\u043f\u0435\u0446\u0438\u0430\u043b\u0438\u0441\u0442 \u043f\u043e \u0440\u0435\u043c\u043e\u043d\u0442\u043d\u044b\u043c \u0440\u0430\u0431\u043e\u0442\u0430\u043c', department_id = 55 WHERE id = 2 AND ldap_code IS NULL;
UPDATE employees SET ldap_code = '60315448', position = E'\u0441\u043f\u0435\u0446\u0438\u0430\u043b\u0438\u0441\u0442 \u043f\u043e \u0440\u0435\u043c\u043e\u043d\u0442\u043d\u044b\u043c \u0440\u0430\u0431\u043e\u0442\u0430\u043c', department_id = 55 WHERE id = 1 AND ldap_code IS NULL;
UPDATE employees SET ldap_code = '60286383', position = E'\u043c\u0435\u043d\u0435\u0434\u0436\u0435\u0440 \u0432\u043d\u0443\u0442\u0440\u0435\u043d\u043d\u0438\u0445 \u0441\u0435\u0440\u0432\u0438\u0441\u043e\u0432 \u043e\u0431\u044a\u0435\u043a\u0442\u0430', department_id = 55 WHERE id = 25 AND ldap_code IS NULL;
UPDATE employees SET ldap_code = '60114527', position = E'\u0438\u043d\u0436\u0435\u043d\u0435\u0440 \u043f\u043e \u044d\u043a\u0441\u043f\u043b\u0443\u0430\u0442\u0430\u0446\u0438\u0438', department_id = 55 WHERE id = 26 AND ldap_code IS NULL;
UPDATE employees SET ldap_code = '60133303', position = E'\u0440\u0443\u043a\u043e\u0432\u043e\u0434\u0438\u0442\u0435\u043b\u044c \u043f\u043e \u044d\u0444\u0444\u0435\u043a\u0442\u0438\u0432\u043d\u043e\u0441\u0442\u0438 \u0431\u0438\u0437\u043d\u0435\u0441\u0430 \u043c\u0430\u0433\u0430\u0437\u0438\u043d\u0430', department_id = 48 WHERE id = 6 AND ldap_code IS NULL;
