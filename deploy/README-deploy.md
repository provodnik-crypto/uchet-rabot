# Выкладка веб-версии (PWA) на lmserv.ru — этап E (выполнено 24.11.2026)

Адрес: **https://lmserv.ru/app/** — статика на FirstVDS, раздаёт Caddy (nginx на
сервере нет, реверс-прокси — Caddy в Docker, контейнер `uchet-caddy-1`).

Собранный пакет: `web-deploy.zip` (в корне репозитория, в git не попадает).
Пересборка: `cd app; npx expo export --platform web; node scripts\patch-web.mjs`,
затем упаковать содержимое `app\dist\` (НЕ сам каталог) в zip.

## Как устроено на сервере (188.120.235.129, root)

- Статика: `/opt/uchet/data/app/` (index.html, _expo/, assets/, icons/, manifest).
- docker-compose `/opt/uchet/docker-compose.yml`: у сервиса caddy добавлен волюм
  `./data/app:/srv/app:ro`.
- Caddyfile `/opt/uchet/Caddyfile` — блок перед catch-all:

```caddy
@app path /app/*
handle @app {
    @nocache path /app/index.html /app/manifest.webmanifest
    header @nocache Cache-Control "no-cache, must-revalidate"
    @hashed path /app/assets/* /app/_expo/* /app/icons/*
    header @hashed Cache-Control "public, max-age=2592000, immutable"
    uri strip_prefix /app
    root * /srv/app
    try_files {path} {path}/ /index.html
    file_server
}
```

Сертификаты Let's Encrypt Caddy получает сам; `/rest/v1/*` и остальной API
проксируются на api-gw:8000 как раньше (блоки выше catch-all).

## Шаги обновления версии

```bash
# локально: пересборка + zip
cd app && npx expo export --platform web && node scripts\patch-web.mjs
Compress-Archive -Path app\dist\* -DestinationPath web-deploy.zip -Force

# на сервере (Posh-SSH / scp)
scp web-deploy.zip root@188.120.235.129:/tmp/
ssh root@188.120.235.129 "unzip -o /tmp/web-deploy.zip -d /opt/uchet/data/app"
```

Перезапуск Caddy не нужен: файлы читаются с диска. Если менялся Caddyfile —
сначала `caddy validate` (через docker run с bind-mount файла), затем
`docker compose up -d caddy`.

## Проверка после выкладки (выполнена 24.11.2026)

1. `https://lmserv.ru/app/` открывает логин-экран «Учёт работ», SPA-редирект на
   `/app/login` работает; прямой адрес `/app/requests/1` открывает приложение.
2. `/app/manifest.webmanifest` — 200, `Cache-Control: no-cache, must-revalidate`.
3. `/app/icons/icon-192.png` — 200, `public, max-age=2592000, immutable`.
4. В DevTools → Network все запросы только к lmserv.ru — зарубежных доменов нет.
5. Бэкапы конфигов: `/opt/uchet/backups/Caddyfile.bak-20261124-app`,
   `docker-compose.yml.bak-20261124-app`.

## Ограничения (сообщить сотрудникам с айфонами)

- iOS может чистить данные сайтов после 7 дней неиспользования → повторный вход по LDAP.
- Push-уведомлений в веб-версии нет.
- Обновление подхватывается при открытии страницы (потянет за шторки/перезапуск ярлыка).
