-- Миграция 57: отделы новых магазинов приведены к справочнику магазина 031 (решение заказчика 12.12.2026).
-- HR-файлы используют полные названия направлений; в приложении — короткие имена из 031.
-- Сотрудники переведены на каноничные отделы, опустевшие отделы из заливки скрыты (is_active=false).
-- «стажеры» (3 чел.) оставлены активными — каноничного аналога нет.
-- Бэкап: bak_20261212_departments, bak_20261212_employees (до заливки) + JSON в %TEMP%\opencode.
-- Откат: supabase/rollback/20261212000003_departments_merge_down.sql

update public.employees set department_id = 22 where department_id = 115; -- лакокрасочные изделия -> Краски
update public.employees set department_id = 3  where department_id = 116; -- отделочные материалы -> Декор
update public.employees set department_id = 2  where department_id = 117; -- настенная и напольная плитка -> Плитка
update public.employees set department_id = 5  where department_id = 118; -- водоканализационные системы - отопление -> Водоснабжение
update public.employees set department_id = 60 where department_id = 119; -- Активные продажи ПРО «ПГС+ИЖС» -> Активные продажи ПРО «ПГС»
update public.employees set department_id = 60 where department_id = 120; -- Активные продажи ПРО «ИЖС» -> Активные продажи ПРО «ПГС»
update public.employees set department_id = 3  where department_id = 122; -- Активные продажи ПРО «Декор» -> Декор

update public.departments set is_active = false where id in (115, 116, 117, 118, 119, 120, 122);
