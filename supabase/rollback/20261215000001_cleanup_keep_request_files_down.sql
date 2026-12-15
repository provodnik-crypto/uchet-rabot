-- откат: прежняя уборка (без учёта request_files) — вложения заявок снова будут удаляться через сутки
create or replace function public.photo_cleanup_batch(p_limit integer default 200)
 returns table(path text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
begin
  return query
    select t.path from photo_trash t
    where not exists (select 1 from entry_photos p where p.path = t.path or p.thumb_path = t.path)
      and not exists (select 1 from extra_photos x where x.path = t.path or x.thumb_path = t.path)
    limit greatest(p_limit, 1);
  if to_regclass('storage.objects') is not null then
    return query execute
      'select o.name from storage.objects o
       where o.bucket_id = ''work-photos'' and o.created_at < now() - interval ''1 day''
         and not exists (select 1 from public.entry_photos p where p.path = o.name or p.thumb_path = o.name)
         and not exists (select 1 from public.extra_photos x where x.path = o.name or x.thumb_path = o.name)
       limit $1' using greatest(p_limit, 1);
  end if;
end $function$
