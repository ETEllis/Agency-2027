// The server also lists personal endpoints. A provider's display name is never
// enough to authorize sending a pasted key to it. Keep custom lookups manual.
const destinations = new Map([
  ['responses', ['responses', 'https://api.openai.com/v1']],
  ['anthropic', ['anthropic', 'https://api.anthropic.com/v1']],
  ['gemini', ['gemini', 'https://generativelanguage.googleapis.com/v1beta']],
  ['openrouter', ['openrouter', 'https://openrouter.ai/api/v1']],
  ['refuseless', ['compatible', 'https://api.refuseless.com/v1']],
  ['deepseek', ['compatible', 'https://api.deepseek.com']],
  ['zai', ['compatible', 'https://api.z.ai/api/paas/v4']],
  ['moonshot', ['compatible', 'https://api.moonshot.ai/v1']],
  ['qwen', ['compatible', 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1']],
  ['minimax', ['compatible', 'https://api.minimax.io/v1']],
  ['xai', ['compatible', 'https://api.x.ai/v1']],
  ['mistral', ['compatible', 'https://api.mistral.ai/v1']],
  ['groq', ['compatible', 'https://api.groq.com/openai/v1']],
  ['together', ['compatible', 'https://api.together.ai/v1']],
  ['fireworks', ['compatible', 'https://api.fireworks.ai/inference/v1']],
]);

export function namedProvider(service) {
  const destination = destinations.get(service?.id);
  return Boolean(
    destination &&
    service.method === 'api' &&
    service.provider === destination[0] &&
    (service.baseURL === destination[1] || (!service.baseURL && service.provider !== 'compatible')),
  );
}

export function suggestedVoice(voices, saved, locale = globalThis.navigator?.language || '') {
  const language = (value) => (value || '').toLowerCase().replaceAll('_', '-');
  const target = language(locale);
  const score = (voice) => {
    const lang = language(voice.language);
    const match = lang === target ? 4 : lang.split('-')[0] === target.split('-')[0] ? 2 : 0;
    return match + (voice.item?.default ? 1 : 0);
  };
  return (
    voices.find((v) => v.id === saved) ||
    voices.reduce((best, v) => (!best || score(v) > score(best) ? v : best), null)
  );
}

export function starterSize(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) return '';
  if (bytes >= 1e9) return (bytes / 1e9).toLocaleString(undefined, { maximumFractionDigits: 2 }) + ' GB';
  return Math.max(1, Math.round(bytes / 1e6)).toLocaleString() + ' MB';
}

// Read the whole library before offering to save a key. A partial list is
// misleading when someone's personal voices appear only on later pages.
export async function voiceCatalog(provider, readPage, signal) {
  const voices = new Map();
  const models = new Set();
  const seen = new Set();
  let cursor = '';
  let detail = '';
  do {
    signal.throwIfAborted();
    if (seen.has(cursor)) throw new Error('The voice library repeated a page. Try again.');
    seen.add(cursor);
    const page = await readPage(cursor);
    signal.throwIfAborted();
    for (const voice of page.voices || []) {
      if (voice.id?.startsWith(provider + ':') && !voices.has(voice.id)) voices.set(voice.id, voice);
    }
    for (const model of page.models || []) if (typeof model === 'string' && model) models.add(model);
    detail ||= page.detail;
    cursor = page.next;
  } while (cursor);
  return { voices: [...voices.values()], models: [...models], detail };
}
