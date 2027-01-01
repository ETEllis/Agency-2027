import { h, field, size, btn, ib, submit, count } from './ui.js';

const types =
  'go js mjs ts tsx jsx html css md json py rs swift kt java sh txt sql rb yaml yml toml vue c h cpp cs lua'.split(
    ' ',
  );
const encoder = new TextEncoder();
const sensitiveName =
  /(^|[._/-])(secret[s]?|passw(or)?d[s]?|credential[s]?|auth.?token[s]?|id_rsa|env|pem|pfx|key)([._/-]|$)/i;
const sensitiveText =
  /-----BEGIN [^-]{0,40}PRIVATE KEY-----|(?:api[_-]?key|access[_-]?token|password|secret)\s*["']?\s*[:=]\s*["']?[^\s"']{10,}|(?:^|\s)(?:sk-[\w-]{24,}|gh[pousr]_[A-Za-z0-9]{30,}|AKIA[A-Z0-9]{16})/i;
export const canAttach = (preset) => ['pair', 'overnight'].includes(preset);

export function validateSources(list) {
  if (list.length > 12) throw new Error('Choose at most 12 files.');
  const seen = new Set();
  let total = 0;
  for (const file of list) {
    const parts = file.name.split('/');
    const suffix = file.name.split('.').at(-1).toLowerCase();
    if (
      file.name.length > 150 ||
      !parts.every((s) => /^[A-Za-z0-9_-][A-Za-z0-9._-]*$/.test(s)) ||
      !file.name.includes('.') ||
      !types.includes(suffix)
    ) {
      throw new Error(
        'Use a relative text or source path up to 150 characters. No hidden files, spaces or parent directories.',
      );
    }
    if (seen.has(file.name.toLowerCase()))
      throw new Error('A path appears twice. Give each file a unique relative name.');
    if (
      sensitiveName.test(file.name) ||
      /secret|credential/i.test(file.name) ||
      sensitiveText.test(file.text) ||
      /Bearer [a-z0-9_-]{25,}/i.test(file.text)
    )
      throw new Error('A selected file may contain a credential. Remove it before sharing.');
    if (file.text.includes('\0')) throw new Error('Only plain UTF-8 text files are supported.');
    total += encoder.encode(file.text).length;
    if (total > 80000)
      throw new Error('Choose a smaller set of files. The total limit is 80,000 bytes.');
    seen.add(file.name.toLowerCase());
  }
  return total;
}
export async function readSources(files, existing = []) {
  if (existing.length + files.length > 12) throw new Error('Choose at most 12 files.');
  const remaining = 80000 - validateSources(existing);
  if (files.reduce((n, f) => n + f.size, 0) > remaining)
    throw new Error('Selected files exceed the 80,000-byte limit.');
  const selected = await Promise.all(
    files.map(async (file) => {
      const bytes = await file.arrayBuffer();
      let text;
      try {
        text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);
      } catch {
        throw new Error('Choose UTF-8 encoded source files.');
      }
      return { name: file.name, text };
    }),
  );
  const result = existing.concat(selected);
  validateSources(result);
  return result;
}
export function attachmentButton(files = []) {
  return btn(
    'attach',
    files.length ? count(files.length, 'file') : 'Add source files',
    'file',
    '',
    'linkish',
  );
}
export function attachmentSheet(list) {
  const total = validateSources(list);
  return h`<form data-form="attachments" class="stack">
    <p>Choose up to 12 UTF-8 files for this assignment. Automatic test execution is limited to supported single-package Go workspaces. Review every file for private material and secrets.</p>
    <label class="field"><span>Add files</span><input type="file" name="sources" accept="${types.map((t) => '.' + t).join(',')}" multiple></label>
    <div class="between"><b>${count(list.length, 'file')}</b><small>${total.toLocaleString()} of 80,000 bytes</small></div>
    ${list.map(
      (file, i) => h`<div class="attachment">
      <div class="source-row">${field('path' + i, 'Relative path', file.name, { required: true })}${ib('removeSource', 'Remove ' + file.name, 'close', String(i))}</div>
      <details><summary>Review ${size(encoder.encode(file.text).length)}</summary><pre class="document" tabindex="0">${file.text}</pre></details>
    </div>`,
    )}
    <small>Files stay in this tab until you submit the brief. Sending a brief shares its files with the office and the selected model routes.</small>
    ${submit(list.length ? 'Attach reviewed files' : 'Done', 'check')}
  </form>`;
}
export function readPaths(form, list) {
  const fields = new FormData(form);
  return list.map((file, i) => ({ ...file, name: String(fields.get('path' + i) || '').trim() }));
}
export function asMap(list) {
  validateSources(list);
  return Object.fromEntries(list.map(({ name, text }) => [name, text]));
}
