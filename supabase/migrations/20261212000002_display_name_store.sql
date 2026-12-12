-- Миграция 56: коллизии отображаемых имён — в пределах магазина, не глобально.
-- Фон: триггер employees_before_write нумеровал «Имя Ф. 2» по всем магазинам сразу,
-- после заливки 2546 сотрудников (миграция 55) 1469 имён получили номер («Иван П. 2»)
-- из-за совпадений между магазинами. Условие существования сужено до store_id.
-- После применения имена пересобраны: update employees set first_name = first_name
-- (выполнено 12.12.2026, номерных имён осталось 347 — реальные совпадения внутри магазина).
-- Уникального индекса на display_name нет — ограничение только в триггере.
-- Откат: supabase/rollback/20261212000002_display_name_store_down.sql

create or replace function public.employees_before_write() returns trigger
language plpgsql security definer set search_path to 'public' as $fn$
declare
  base text;
  n int := 1;
begin
  new.first_name := trim(new.first_name);
  new.last_initial := nullif(upper(trim(coalesce(new.last_initial, ''))), '');
  if new.role <> 'service' then
    new.first_name := upper(left(new.first_name, 1)) || substr(new.first_name, 2);
  end if;
  base := new.first_name || coalesce(' ' || new.last_initial || '.', '');
  new.display_name := base;
  while new.is_active and exists (
    select 1 from employees e
    where e.is_active and e.store_id is not distinct from new.store_id
      and lower(e.display_name) = lower(new.display_name) and e.id is distinct from new.id
  ) loop
    n := n + 1;
    new.display_name := base || ' ' || n;
  end loop;

  -- Значок: первый ещё не занятый активными сотрудниками; если заняты все — самый редкий.
  if new.icon is null and new.role <> 'service' then
    select i into new.icon
    from generate_series(1, 12) i
    order by (select count(*) from employees e where e.icon = i and e.is_active and e.id is distinct from new.id), i
    limit 1;
  end if;
  return new;
end $fn$;

-- Пересобрать имена у всех (нумерация теперь в пределах магазина).
update public.employees set first_name = first_name where true;
