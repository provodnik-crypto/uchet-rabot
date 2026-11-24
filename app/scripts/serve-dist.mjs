// Локальный тест собранной веб-версии: node scripts/serve-dist.mjs [порт]
// Раздаёт dist/ со SPA-редиректом (все пути → index.html), как nginx на проде.
import { createServer } from 'node:http';
import { readFile, stat } from 'node:fs/promises';
import { join, extname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../dist', import.meta.url));
const port = Number(process.argv[2] || 8090);
const mime = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript',
  '.css': 'text/css',
  '.json': 'application/json',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
  '.otf': 'font/otf',
  '.ttf': 'font/ttf',
  '.webmanifest': 'application/manifest+json',
};

const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://x');
    let path = decodeURIComponent(url.pathname);
    if (path === '/app' || path.startsWith('/app/')) path = path.slice(4) || '/'; // baseUrl /app
    let file = join(root, path === '/' ? 'index.html' : path);
    try {
      const s = await stat(file);
      if (s.isDirectory()) file = join(file, 'index.html');
    } catch {
      file = join(root, 'index.html'); // SPA-редирект
    }
    const body = await readFile(file);
    const headers = { 'Content-Type': mime[extname(file)] || 'application/octet-stream' };
    if (path === '/index.html' || path === '/manifest.webmanifest') {
      headers['Cache-Control'] = 'no-cache, must-revalidate';
    } else if (path.startsWith('/assets/') || path.startsWith('/_expo/')) {
      headers['Cache-Control'] = 'public, max-age=2592000, immutable';
    }
    res.writeHead(200, headers);
    res.end(body);
  } catch {
    res.writeHead(500);
    res.end('error');
  }
});
server.listen(port, () => console.log(`serving dist on http://localhost:${port}`));
