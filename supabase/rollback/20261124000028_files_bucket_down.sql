-- down: restore previous bucket settings (jpeg only, 2MB)
update storage.buckets
set allowed_mime_types = array['image/jpeg']::text[],
  file_size_limit = 2097152
where id = 'work-photos';
