// Regenerate the static role seals and shared visual assets with Node.js 22+.
// The credited roles use the same optical shapes as the application.
import { mkdir, readFile, writeFile, copyFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { pairMark } from '../internal/studio/web/trace.js';

const base = fileURLToPath(new URL('../', import.meta.url));
const web = path.join(base, 'internal/studio/web');
const directory = path.resolve(process.argv[2] || path.join(base, 'launch/site/assets'));
await mkdir(directory, { recursive: true });
for (const name of [
  'mark.svg',
  'agency-signature.woff2',
  'instrument-sans-latin-wght-normal.woff2',
  'instrument-sans-OFL.txt',
  'agency-signature-OFL.txt',
  'magicui-LICENSE.txt',
  'Orbit.webp',
  'Reach.webp',
  'Veil.webp',
  'observatory.js',
  'appearance.js',
  'porcelain.svg',
  'satin.svg',
]) {
  await copyFile(path.join(web, name), path.join(directory, name));
}
const sheet = await readFile(path.join(web, 'trace.css'), 'utf8');
for (let i = 0; i < 6; i++) {
  const tokens = sheet.match(new RegExp('\\.hue-' + i + '\\s*\\{([^}]+)\\}'))?.[1];
  if (!tokens) throw Error('Role ' + i + ' needs an optical palette');
  const palette = new Map([...tokens.matchAll(/(--[a-z]+)\s*:\s*(#[0-9a-f]+)/gi)].map(([, k, v]) => [k, v]));
  const mark = pairMark(i, 1)
    .text.replace('<svg ', '<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" ')
    .replace(/var\((--[a-z]+)\)/g, (_, k) => palette.get(k))
    .replace(/ +$/gm, '');
  if (mark.includes('undefined')) throw Error('Unknown material');
  await writeFile(path.join(directory, 'crew-' + (i + 1) + '.svg'), mark + '\n');
}
