#!/usr/bin/env node
// SermonEdit brand files, from the Figma "SermonEdit Logo Design" file:
// a gold steeple whose door is a playhead, on Chapel Green.
// Writes Branding/*.svg, Branding/*.png, Branding/companion/ (button images)
// and Resources/AppIcon.png.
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

// Bitfocus Companion button images (72 x 72), as in the Figma file.
const keys = [
  { label: 'Play / pause', text: 'PLAY', glyph: 'M16 11v22l14-11z M35 11v22', bg: '#203f37', fg: '#fff6e8' },
  { label: 'Mark in', text: 'IN', glyph: 'M23 10h-7v25h7m1-13h14m-5-5 5 5-5 5', bg: '#334d46', fg: '#fff6e8' },
  { label: 'Mark out', text: 'OUT', glyph: 'M28 10h7v25h-7m-13-13h13m-5-5 5 5-5 5', bg: '#334d46', fg: '#fff6e8' },
  { label: 'Add marker', text: 'MARK', glyph: 'M17 10h17v25l-8.5-6-8.5 6z', bg: '#4d3c2d', fg: '#ffe1aa' },
  { label: 'Add a cut', text: 'CUT', glyph: 'M16 12l20 22m0-22L16 34m-2-2a4 4 0 1 0 8 0 4 4 0 0 0-8 0m16 0a4 4 0 1 0 8 0 4 4 0 0 0-8 0', bg: '#4d3c2d', fg: '#ffe1aa' },
  { label: 'Export clip', text: 'EXPORT', glyph: 'M26 30V9m-8 8 8-8 8 8m-19 7v12h22V24', bg: '#e8bd78', fg: '#20342b' },
];
const keyFile = k => svg(72, 72,
  `<rect width="72" height="72" fill="${k.bg}"/>` +
  `<path transform="translate(10 5)" d="${k.glyph}" fill="none" stroke="${k.fg}" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>` +
  `<text x="36" y="59" text-anchor="middle" font-family="Arial,Helvetica,sans-serif" font-size="11" font-weight="700" fill="${k.fg}">${k.text}</text>`);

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
  const kdir = path.join(dir, 'companion');
  fs.mkdirSync(kdir, { recursive: true });
  for (const k of keys) {
    const name = `sermonedit-${k.text.toLowerCase()}`;
    fs.writeFileSync(path.join(kdir, `${name}.svg`), keyFile(k));
    await render(keyFile(k), 72, path.join(kdir, `${name}-72.png`));
  }
  fs.writeFileSync(path.join(kdir, 'README.txt'),
    'SermonEdit button images for Bitfocus Companion (72 x 72 PNG).\n' +
    'In Companion, edit a button and choose the PNG as its image.\n\n' +
    keys.map(k => `${k.text}: ${k.label}`).join('\n') +
    '\n\nThese are artwork only: set each button\'s actions in Companion.\n');
  for (const c of ['gold', 'green', 'cream'])
    await render(files[`sermonedit-steeple-${c}.svg`], 1024, path.join(dir, `sermonedit-steeple-${c}-1024.png`));
  await browser.close();
  console.log('wrote Branding/ and Resources/AppIcon.png');
})();
