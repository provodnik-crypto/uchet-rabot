-- Откат миграции 56: вернуть глобальную нумерацию имён «Имя Ф. 2» (как до 12.12.2026).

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
    where e.is_active and lower(e.display_name) = lower(new.display_name) and e.id is distinct from new.id
  ) loop
    n := n + 1;
    new.display_name := base || ' ' || n;
  end loop;

  if new.icon is null and new.role <> 'service' then
    select i into new.icon
    from generate_series(1, 12) i
    order by (select count(*) from employees e where e.icon = i and e.is_active and e.id is distinct from new.id), i
    limit 1;
  end if;
  return new;
end $fn$;

update public.employees set first_name = first_name where true;
