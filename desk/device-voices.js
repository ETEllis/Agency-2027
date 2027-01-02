// Browser speech stays on the current device. Remote voices offered by some
// browsers are excluded so a local conversation never silently goes online.
export function deviceVoices() {
  const engine = globalThis.speechSynthesis;
  if (!engine?.getVoices || !globalThis.SpeechSynthesisUtterance) return [];
  const voices = new Map();
  for (const item of engine.getVoices()) {
    if (!item.localService) continue;
    const id = 'device:' + encodeURIComponent(JSON.stringify([item.name, item.lang, item.voiceURI]));
    voices.set(id, { id, name: item.name, language: item.lang, provider: 'device', item });
  }
  return [...voices.values()];
}

const key = (s) => 'agency.deviceVoice.v1.' + JSON.stringify([s.node || s.host, s.me.id]);
export function preferredVoice(s) {
  try {
    return localStorage.getItem(key(s)) || '';
  } catch {
    return '';
  }
}
export function chooseDeviceVoice(s, id) {
  try {
    if (id?.startsWith('device:')) localStorage.setItem(key(s), id);
    else localStorage.removeItem(key(s));
  } catch {
    if (id?.startsWith('device:'))
      throw new Error('This browser can’t save a device voice. Enable site storage or choose a host voice.');
  }
}

export function speakOnDevice(id, text, signal, start) {
  const found = deviceVoices().find((voice) => voice.id === id);
  if (!found) return Promise.reject(new Error('The selected device voice is unavailable.'));
  if (signal.aborted) return Promise.reject(new DOMException('Stopped', 'AbortError'));
  return new Promise((resolve, reject) => {
    const message = new SpeechSynthesisUtterance(text);
    message.voice = found.item;
    message.lang = found.language;
    const settle = (error) => {
      signal.removeEventListener('abort', stop);
      message.onstart = message.onend = message.onerror = null;
      if (error) reject(error);
      else resolve();
    };
    const stop = () => {
      settle(new DOMException('Stopped', 'AbortError'));
      speechSynthesis.cancel();
    };
    signal.addEventListener('abort', stop, { once: true });
    message.onstart = start || null;
    message.onend = () => settle();
    message.onerror = () => settle(new Error('Device speech is unavailable. Choose a different voice.'));
    try {
      speechSynthesis.speak(message);
    } catch (error) {
      settle(error);
    }
  });
}
