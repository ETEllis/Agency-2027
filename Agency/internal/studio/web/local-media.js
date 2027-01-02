import { $, h, icon, byID, mount, txt, size } from './ui.js';

export function mediaKinds(state, id) {
  const profile = byID(state?.profiles, id);
  if (
    !state?.me.owner ||
    id !== 'starter' ||
    profile?.provider !== 'starter' ||
    !profile.local ||
    !profile.ready ||
    profile.baseURL
  )
    return [];
  if (profile.model === 'lfm-omni') return ['image', 'audio'];
  return profile.model === 'qwen-light' ? ['image'] : [];
}

export function mediaButton(state, id) {
  const kinds = mediaKinds(state, id);
  if (!kinds.length) return '';
  return h`<button type="button" class="btn linkish media-key" data-action="localMedia">
    ${icon('plus', 15)}${kinds.includes('audio') ? 'Add a photo or recording' : 'Add a photo'}</button>`;
}

const formats = {
  image: ['image/jpeg', 'image/png'],
  audio: ['audio/wav', 'audio/x-wav', 'audio/wave'],
};

export function fileKind(file, allowed) {
  if (!file?.size) throw new Error('Choose a file that contains a photo or recording.');
  if (file.size > 5 * 1024 * 1024) throw new Error('Choose a file of 5 MiB or less.');
  const kind = allowed.find((type) => formats[type].includes(file.type));
  if (!kind)
    throw new Error(
      allowed.includes('audio') ? 'Choose a JPEG, PNG or WAV file.' : 'Choose a JPEG or PNG photo.',
    );
  return kind;
}

export function checkRecording(buffer) {
  const problem = new Error('Choose a 16-bit PCM WAV recording, up to 30 seconds long.');
  const view = new DataView(buffer);
  const tag = (offset) => String.fromCharCode(...new Uint8Array(buffer, offset, 4));
  if (
    view.byteLength < 44 ||
    tag(0) !== 'RIFF' ||
    tag(8) !== 'WAVE' ||
    view.getUint32(4, true) + 8 !== view.byteLength
  )
    throw problem;
  let rate,
    bytesPerFrame,
    samples = 0;
  for (let i = 12; i + 8 <= view.byteLength;) {
    const length = view.getUint32(i + 4, true);
    if (i + 8 + length > view.byteLength) throw problem;
    if (tag(i) === 'fmt ') {
      if (rate || length < 16 || view.getUint16(i + 8, true) !== 1 || view.getUint16(i + 22, true) !== 16)
        throw problem;
      const channels = view.getUint16(i + 10, true);
      rate = view.getUint32(i + 12, true);
      bytesPerFrame = view.getUint16(i + 20, true);
      if (
        ![1, 2].includes(channels) ||
        channels * 2 !== bytesPerFrame ||
        rate < 8000 ||
        rate > 48000 ||
        view.getUint32(i + 16, true) !== rate * bytesPerFrame
      )
        throw problem;
    } else if (tag(i) === 'data') {
      if (samples || !rate || !length) throw problem;
      samples = length;
    }
    i += 8 + length + (length % 2);
  }
  if (!samples || !rate || !bytesPerFrame || samples % bytesPerFrame || samples > 30 * rate * bytesPerFrame)
    throw problem;
}

function readBase64(file, signal) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    const abort = () => reader.abort();
    signal.throwIfAborted();
    signal.addEventListener('abort', abort, { once: true });
    reader.onloadend = () => {
      signal.removeEventListener('abort', abort);
      if (reader.error || !reader.result) reject(new Error('The file could not be read.'));
      else resolve(reader.result.split(',')[1]);
    };
    reader.readAsDataURL(file);
  });
}

// No file bytes enter the draft, local storage or the normal submission path.
// A local model receives the chosen file only after the separate review action.
export function addLocalMedia(api, append) {
  const state = api.current();
  const id = api.selectedModel();
  const kinds = mediaKinds(state, id);
  if (!kinds.length) throw new Error('Select a downloaded model that can read this file.');
  const model = byID(state.profiles, id);
  const controller = new AbortController();
  const { signal } = controller;
  const audio = kinds.includes('audio');
  let previewURL;
  const release = () => {
    if (previewURL) URL.revokeObjectURL(previewURL);
    previewURL = null;
  };
  api.open(
    audio ? 'Add a photo or recording' : 'Add a photo',
    h`<div class="stack media-panel">
    <p>${model.name} can read a file privately in this office. Only the text you approve will go into your brief.</p>
    <label class="field"><span>${audio ? 'Photo or recording' : 'Photo'}</span>
      <input type="file" name="local-file" accept="${kinds.flatMap((kind) => formats[kind]).join(',')}">
      <small>${audio ? 'JPEG, PNG or 16-bit WAV (up to 30 seconds)' : 'JPEG or PNG'} · up to 5 MiB</small>
    </label>
    <div class="media-preview"></div>
    <label class="field"><span>What should your Director look for?</span>
      <textarea name="media-prompt" rows="2" maxlength="1000" placeholder="Describe the important details" autocomplete="off"></textarea>
    </label>
    <small id="media-privacy">When you choose Analyze, the file and question go only to your local model.</small>
    <button type="button" class="btn solid" data-media="read" disabled>${icon('search', 17)}Analyze</button>
    <p role="status" id="media-status"></p>
    <div class="stack media-review" hidden>
      <label class="field"><span>Review and edit before adding</span>
        <textarea name="media-notes" rows="6" autocomplete="off"></textarea></label>
      <small>Your existing brief stays intact. Check the details before you share the text with a team.</small>
      <button type="button" class="btn solid" data-media="append">${icon('plus', 17)}Add text to brief</button>
    </div>
  </div>`,
    false,
    () => {
      controller.abort();
      release();
    },
  );
  const root = $('.media-panel', api.root);
  const field = $('[name=local-file]', root);
  const preview = $('.media-preview', root);
  const review = $('.media-review', root);
  const prompt = $('[name=media-prompt]', root);
  const notes = $('[name=media-notes]', root);
  const read = $('[data-media=read]', root);
  const status = (message) => txt('#media-status', message, root);
  const feedback = (message) => txt('#sheet-error', message, api.root);
  const current = () => !signal.aborted && root.isConnected && api.root.open;
  const sameModel = () =>
    current() &&
    api.selectedModel() === id &&
    api.current()?.defaultModel === id &&
    byID(api.current()?.profiles, id)?.model === model.model &&
    mediaKinds(api.current(), id).length > 0;
  const clearNotes = () => {
    review.hidden = true;
    notes.value = '';
    feedback('');
  };
  prompt.oninput = clearNotes;
  field.onchange = () => {
    release();
    clearNotes();
    read.disabled = true;
    preview.replaceChildren();
    status('');
    const file = field.files[0];
    if (!file) return;
    try {
      const kind = fileKind(file, kinds);
      previewURL = URL.createObjectURL(file);
      mount(
        preview,
        kind === 'audio'
          ? h`<audio controls preload="metadata" src="${previewURL}" aria-label="Selected recording"></audio>`
          : h`<img src="${previewURL}" alt="Selected photo">`,
      );
      prompt.closest('label').hidden = kind === 'audio';
      txt(
        '#media-privacy',
        kind === 'audio'
          ? 'Analyze transcribes English speech with your local model.'
          : 'When you choose Analyze, the file and question go only to your local model.',
        root,
      );
      status(size(file.size) + ' selected. Nothing sent yet.');
      read.disabled = false;
    } catch (error) {
      feedback(error.message);
    }
  };
  read.onclick = async () => {
    const file = field.files[0];
    if (!file || read.disabled) return;
    clearNotes();
    field.disabled = prompt.disabled = read.disabled = true;
    status('Reading your file…');
    try {
      const kind = fileKind(file, kinds);
      if (kind === 'audio') checkRecording(await file.arrayBuffer());
      else {
        const photo = $('img', preview);
        await photo.decode();
        if (
          photo.naturalWidth > 4096 ||
          photo.naturalHeight > 4096 ||
          photo.naturalWidth * photo.naturalHeight > 6000000
        )
          throw new Error('Choose a smaller photo, up to 6 megapixels and 4,096 pixels per side.');
      }
      const data = await readBase64(file, signal);
      if (!sameModel()) throw new Error('The model changed. Select your local model and try again.');
      const answer = await api.post(
        'setup/understand',
        {
          kind,
          data,
          prompt: kind === 'audio' ? '' : prompt.value.trim() || prompt.placeholder,
        },
        signal,
      );
      if (!current()) return;
      if (!sameModel() || answer.local === false || (answer.model && answer.model !== model.model))
        throw new Error('The model changed. Review your selection and try again.');
      if (typeof answer.text !== 'string' || !answer.text.trim())
        throw new Error('No text was returned. Try a different question.');
      notes.value = answer.text.trim();
      status('');
      review.hidden = false;
      notes.focus({ preventScroll: true });
      review.scrollIntoView({ block: 'nearest' });
    } catch (error) {
      if (current()) {
        status('');
        feedback(error.status === 404 ? 'Update this office to analyze files locally.' : error.message);
      }
    } finally {
      if (current()) field.disabled = prompt.disabled = read.disabled = false;
    }
  };
  $('[data-media=append]', root).onclick = () => {
    if (!current() || review.hidden) return;
    if (!notes.value.trim()) return feedback('Enter some text to add to your brief.');
    try {
      append(notes.value.trim());
    } catch (error) {
      feedback(error.message);
    }
  };
}
