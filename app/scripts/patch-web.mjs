// Патчит dist/index.html после `npx expo export --platform web`:
// добавляет PWA-метаданные (manifest, иконка айфона, standalone, theme-color).
// Expo с output:"single" игнорирует app/+html.tsx, поэтому правим собранный файл.
// Запуск после каждой веб-сборки: node scripts/patch-web.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const file = fileURLToPath(new URL('../dist/index.html', import.meta.url));
let html = readFileSync(file, 'utf8');
if (html.includes('og:title') && html.includes('manifest.webmanifest')) {
  console.log('PWA tags already present in dist/index.html');
} else {
  html = html.replace('<html lang="en">', '<html lang="ru">');
  // viewport-fit=cover — safe-area на айфонах (вырез, «домашняя» полоска)
  html = html.replace('shrink-to-fit=no"', 'shrink-to-fit=no, viewport-fit=cover"');
  const tags = [
    '<meta name="theme-color" content="#FDC300" />',
    '<meta name="apple-mobile-web-app-capable" content="yes" />',
    '<meta name="apple-mobile-web-app-status-bar-style" content="default" />',
    '<meta name="apple-mobile-web-app-title" content="LM сервис" />',
    '<link rel="manifest" href="/app/manifest.webmanifest" />',
    '<link rel="apple-touch-icon" href="/app/apple-touch-icon.png" />',
    // превью ссылки в мессенджерах (Telegram/WhatsApp): имя, картинка-логотип, описание
    '<meta property="og:title" content="LM сервис" />',
    '<meta property="og:description" content="Создание заявок быстро и удобно через мобильное приложение" />',
    '<meta property="og:image" content="https://lmserv.ru/app/icons/icon-512.png" />',
    '<meta property="og:url" content="https://lmserv.ru/app/" />',
    '<meta property="og:type" content="website" />',
  ].join('\n    ');
  html = html.replace('</head>', `    ${tags}\n  </head>`);
  html = html.replace(/<title>[\s\S]*?<\/title>/, '<title>LM сервис</title>');
  writeFileSync(file, html);
  console.log('PWA tags patched into dist/index.html');
}
