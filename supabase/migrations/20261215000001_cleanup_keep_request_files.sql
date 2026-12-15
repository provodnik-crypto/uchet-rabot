-- photo_cleanup_batch: не удалять файлы-вложения заявок (request_files).
-- Робот-уборка (крон photo-cleanup, каждые 15 мин) удалял из хранилища объекты старше суток,
-- на которые не ссылаются entry_photos/extra_photos; вложения заявок ссылаются только из
-- request_files — потому жили ровно сутки и исчезали (найдено 15.12: все 7 вложений удалены).
-- Фикс зеркалит исключение extra_photos из 20261023000001. Откат: rollback/20261215000001_...down.sql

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
      and not exists (select 1 from request_files f where f.path = t.path)
    limit greatest(p_limit, 1);
  if to_regclass('storage.objects') is not null then
    return query execute
      'select o.name from storage.objects o
       where o.bucket_id = ''work-photos'' and o.created_at < now() - interval ''1 day''
         and not exists (select 1 from public.entry_photos p where p.path = o.name or p.thumb_path = o.name)
         and not exists (select 1 from public.extra_photos x where x.path = o.name or x.thumb_path = o.name)
         and not exists (select 1 from public.request_files f where f.path = o.name)
       limit $1' using greatest(p_limit, 1);
  end if;
end $function$
