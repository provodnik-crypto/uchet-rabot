// One-off: convert Cyrillic string literals in a SQL file to E'\uXXXX' escapes.
const fs = require('fs');
for (const p of process.argv.slice(2)) {
  let s = fs.readFileSync(p, 'utf8');
  s = s.replace(/'((?:[^']|'')*)'/g, (m, inner) => {
    if (!/[^\x00-\x7F]/.test(inner)) return m;
    const esc = inner
      .replace(/[\u0080-\uFFFF]/g, (c) => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'))
      .replace(/'/g, "''");
    return "E'" + esc + "'";
  });
  fs.writeFileSync(p, s);
  console.log('escaped:', p);
}
