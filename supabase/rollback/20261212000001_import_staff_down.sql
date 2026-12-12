-- Откат миграции 55: удалить сотрудников и отделы 10 магазинов, залитые 12.12.2026.
-- Учётные записи auth.users (МВСО/мастера, email <ldap>@uchet.local) удалить через auth admin API.
-- Бэкап до импорта: bak_20261212_employees, bak_20261212_departments.

delete from public.employees where store_id in (6,7,8,9,10,11,12,13,14,15) and created_at >= '2026-12-12';
delete from public.departments where store_id is null and created_at >= '2026-12-12';
alter table public.employees drop constraint employees_work_phone_check;
alter table public.employees add constraint employees_work_phone_check check (work_phone ~ '^031d{3}$');
