-- Откат 20261124000016: возвращаем пустые LDAP/должность/отдел у штатных МВСО и мастеров.
UPDATE employees SET ldap_code = NULL, position = NULL, department_id = NULL WHERE id = 3;
UPDATE employees SET ldap_code = NULL, position = NULL, department_id = NULL WHERE id = 4;
UPDATE employees SET ldap_code = NULL, position = NULL, department_id = NULL WHERE id = 2;
UPDATE employees SET ldap_code = NULL, position = NULL, department_id = NULL WHERE id = 1;
UPDATE employees SET ldap_code = NULL, position = NULL, department_id = NULL WHERE id = 25;
UPDATE employees SET ldap_code = NULL, position = NULL, department_id = NULL WHERE id = 26;
UPDATE employees SET ldap_code = NULL, position = NULL, department_id = NULL WHERE id = 6;
