-- up: allow document attachments in work-photos bucket (pdf/office/zip/txt), raise size limit to 10MB
update storage.buckets
set allowed_mime_types = array[
  'image/jpeg',
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-powerpoint',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'application/zip',
  'application/x-rar-compressed',
  'text/plain'
]::text[],
  file_size_limit = 10485760
where id = 'work-photos';
