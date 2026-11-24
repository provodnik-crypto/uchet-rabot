-- Откат 20261124000015: убрать функции экрана «Сотрудники».
DROP FUNCTION IF EXISTS public.list_employees(text, integer, text, boolean, integer);
DROP FUNCTION IF EXISTS public.get_employee_info(bigint);
