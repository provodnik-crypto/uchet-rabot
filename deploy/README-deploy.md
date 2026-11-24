# Выкладка веб-версии (PWA) на lmserv.ru — этап E

Собранный пакет: `web-deploy.zip` (в корне репозитория, в git не попадает).
Пересборка: `cd app; npx expo export --platform web; node scripts\patch-web.mjs`, затем упаковать
содержимое `app\dist\` (НЕ сам каталог) в zip.

## Куда класть

Вариант по умолчанию: `https://lmserv.ru/app/` (каталог `/var/www/lmserv/app` на сервере —
скорректировать под реальную структуру, рядом с тем, где лежит `/apk/`).

## nginx (добавить в server-блок lmserv.ru, рядом с location /apk/)

```nginx
# --- PWA «Учёт работ» (этап E) ---
location /app/ {
    alias /var/www/lmserv/app/;
    index index.html;
    # SPA: все неизвестные пути -> index.html (expo-router сам разрулит unmatched)
    try_files $uri $uri/ /app/index.html;
}

# index.html и манифест — БЕЗ кэша (иначе обновления не подхватятся)
location = /app/index.html {
    alias /var/www/lmserv/app/index.html;
    add_header Cache-Control "no-cache, must-revalidate";
}
location = /app/manifest.webmanifest {
    alias /var/www/lmserv/app/manifest.webmanifest;
    add_header Cache-Control "no-cache, must-revalidate";
}

# хэшированные ассеты — кэш надолго
location /app/_expo/ {
    alias /var/www/lmserv/app/_expo/;
    expires 30d;
    add_header Cache-Control "public, immutable";
}

# сжатие JS/JSON/CSS (если gzip ещё не включён глобально)
gzip on;
gzip_types application/javascript application/json text/css image/svg+xml;
gzip_min_length 1024;
```

## Шаги на сервере (SSH)

```bash
# 1. распаковать пакет
mkdir -p /var/www/lmserv/app
unzip -o web-deploy.zip -d /var/www/lmserv/app

# 2. права
chown -R www-data:www-data /var/www/lmserv/app   # или пользователь nginx на этой машине

# 3. nginx: вставить блок выше в server-блок lmserv.ru (nginx -t перед reload!)
nginx -t && systemctl reload nginx
```

## Проверка после выкладки

1. `https://lmserv.ru/app/` открывает логин-экран «Учёт работ».
2. `https://lmserv.ru/app/manifest.webmanifest` отдаётся (Content-Type application/manifest+json —
   если сервер не знает тип, добавить `types { application/manifest+json webmanifest; }`).
3. `https://lmserv.ru/app/icons/icon-192.png` и `apple-touch-icon.png` открываются.
4. Прямой адрес карточки, например `/app/requests/1`, открывает то же приложение (SPA-редирект).
5. В DevTools → Network нет запросов к зарубежным доменам (проверено локально: только lmserv.ru).

## Ограничения (сообщить сотрудникам с айфонами)

- iOS может чистить данные сайтов после 7 дней неиспользования → повторный вход по LDAP.
- Push-уведомлений в веб-версии нет.
- Обновление подхватывается при открытии страницы (потянет за шторки/перезапуск ярлыка).
