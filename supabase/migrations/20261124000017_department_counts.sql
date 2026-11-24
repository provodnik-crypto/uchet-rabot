-- 2026-11-24: счётчики сотрудников по отделам для экрана МВСО «Сотрудники»
-- (жалоба заказчика: «большого списка быть не должно» — первый уровень экрана теперь список отделов).
-- Права: только руководители (как list_employees).

DROP FUNCTION IF EXISTS list_department_counts();

CREATE FUNCTION list_department_counts()
RETURNS TABLE (department_id int, total int, no_account int)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT is_manager() THEN
    RAISE EXCEPTION E'\u041D\u0435\u0442 \u0434\u043E\u0441\u0442\u0443\u043F\u0430';
  END IF;
  RETURN QUERY
  SELECT e.department_id::int,
         count(*)::int,
         count(*) FILTER (WHERE e.user_id IS NULL)::int
  FROM employees e
  WHERE e.is_active AND e.department_id IS NOT NULL
  GROUP BY e.department_id;
END;
$$;

GRANT EXECUTE ON FUNCTION list_department_counts() TO authenticated;
