// Render every mockup in src/ to png/, at its board size from src/canvas.json.
//
// Usage, from the repository root:
//   PW_ROOT="$(npm root -g)/" node docs/design/screens/render.mjs docs/design/screens
// PW_ROOT is where Playwright is installed (globally here); without it, the
// current directory's node_modules is used. Fonts come from Google Fonts, so the
// render needs the network. Reads local files only; writes PNGs into png/.
import { createRequire } from 'module';
import { readFileSync } from 'fs';
import path from 'path';

const require = createRequire(process.env.PW_ROOT || process.cwd() + '/');
const { chromium } = require('playwright');
const dir = process.argv[2] || 'docs/design/screens';
const canvas = JSON.parse(readFileSync(path.join(dir, 'src/canvas.json'), 'utf8'));
const browser = await chromium.launch();
let i = 0;
for (const file of canvas.order) {
  i++;
  const b = canvas.boards[file];
  const page = await browser.newPage({
    viewport: { width: b.w, height: b.h },
    deviceScaleFactor: b.w > 1000 ? 1 : 2,
  });
  await page.goto('file://' + path.resolve(dir, 'src', file), { waitUntil: 'networkidle' });
  await page.evaluate(() => document.fonts.ready);
  const name = String(i).padStart(2, '0') + '-' + file.replace('.dc.html', '') + '.png';
  await page.screenshot({ path: path.join(dir, 'png', name), clip: { x: 0, y: 0, width: b.w, height: b.h } });
  await page.close();
  console.log(name);
}
await browser.close();
