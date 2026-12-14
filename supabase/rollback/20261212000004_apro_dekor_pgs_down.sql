-- Откат миграции 58: вернуть четырёх ПРО-менеджеров в «Декор» (состояние после миграции 57).

update public.employees set department_id = 3
where ldap_code::text in ('60099741', '60124693', '60119382', '60315142') and department_id = 60;
