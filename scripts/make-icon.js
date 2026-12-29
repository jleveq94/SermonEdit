#!/usr/bin/env node
// SermonEdit brand files, from the Figma "SermonEdit Logo Design" file:
// a gold steeple whose door is a playhead, on Chapel Green.
// Writes Branding/*.svg, Branding/*.png and Resources/AppIcon.png.
// Requires Playwright (npm i -g playwright). Then: python3 scripts/make-icns.py
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..');
const GREEN = '#203f37', GOLD = '#e8bd78', CREAM = '#fff6e8';
const outline = 'M242 169h-21v-66l30-21V72l29-38 29 38v10l30 21v66h-63M280 34V12m-11 9h22';
const playhead = 'M259 184V103l49 22-49 22';
const mark = c => `<g fill="none" stroke="${c}" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"><path d="${outline}"/><path d="${playhead}"/></g>`;
const svg = (w, h, body, vb = `0 0 ${w} ${h}`) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="${vb}">${body}</svg>\n`;

const files = {
  'sermonedit-macos-icon.svg': svg(1024, 1024,
    `<rect x="75" y="75" width="874" height="874" rx="208" fill="${GREEN}"/>` +
    `<rect x="93" y="93" width="838" height="838" rx="190" fill="none" stroke="#759085" stroke-width="3"/>` +
    `<g transform="translate(-384 198.4) scale(3.2)">${mark(GOLD)}</g>`),
  'sermonedit-steeple-gold.svg': svg(196, 196, mark(GOLD), '182 0 196 196'),
  'sermonedit-steeple-green.svg': svg(196, 196, mark(GREEN), '182 0 196 196'),
  'sermonedit-steeple-cream.svg': svg(196, 196, mark(CREAM), '182 0 196 196'),
};

(async () => {
  const dir = path.join(ROOT, 'Branding');
  fs.mkdirSync(dir, { recursive: true });
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(dir, name), text);

  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1024, height: 1024 } });
  const render = async (svgText, size, out) => {
    await page.setViewportSize({ width: size, height: size });
    await page.setContent(`<html><body style="margin:0;background:transparent">${svgText.replace(/width="\d+" height="\d+"/, `width="${size}" height="${size}"`)}</body></html>`);
    await page.screenshot({ path: out, omitBackground: true, clip: { x: 0, y: 0, width: size, height: size } });
  };
  await render(files['sermonedit-macos-icon.svg'], 1024, path.join(ROOT, 'Resources', 'AppIcon.png'));
  await render(files['sermonedit-macos-icon.svg'], 1024, path.join(dir, 'sermonedit-macos-1024.png'));
  for (const c of ['gold', 'green', 'cream'])
    await render(files[`sermonedit-steeple-${c}.svg`], 1024, path.join(dir, `sermonedit-steeple-${c}-1024.png`));
  await browser.close();
  console.log('wrote Branding/ and Resources/AppIcon.png');
})();
