// Transport helpers have no UI dependencies. No browser speech-recognition fallback
// is used because the browser's upstream service is outside the office policy.
export async function sse(stream, onEvent) {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  let text = '';
  try {
    for (;;) {
      const { value, done } = await reader.read();
      text += done ? decoder.decode() + '\n\n' : decoder.decode(value, { stream: true });
      const blocks = text.split(/\r?\n\r?\n/);
      text = blocks.pop() || '';
      for (const block of blocks) {
        const data = block
          .split(/\r?\n/)
          .filter((l) => l.startsWith('data:'))
          .map((l) => l.slice(5).trimStart())
          .join('\n');
        if (data) onEvent(JSON.parse(data));
      }
      if (done) break;
    }
  } finally {
    reader.releaseLock();
  }
}
export async function capture(ctx, emit, fail, signal) {
  if (!navigator.mediaDevices?.getUserMedia || !ctx.audioWorklet)
    throw new Error('Voice input requires a secure browser on HTTPS or localhost. Type below to keep working.');
  await ctx.audioWorklet.addModule('./capture.js');
  if (signal.aborted) throw new DOMException('Cancelled', 'AbortError');
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true },
    video: false,
  });
  let source,
    worklet,
    stopped = false;
  const stop = () => {
    if (stopped) return;
    stopped = true;
    stream.getTracks().forEach((t) => t.stop());
    worklet?.port.close();
    source?.disconnect();
    worklet?.disconnect();
  };
  if (signal.aborted) {
    stop();
    throw new DOMException('Cancelled', 'AbortError');
  }
  signal.addEventListener('abort', stop, { once: true });
  try {
    source = ctx.createMediaStreamSource(stream);
    worklet = new AudioWorkletNode(ctx, 'agency-capture', {
      numberOfInputs: 1,
      numberOfOutputs: 1,
      outputChannelCount: [1],
    });
    worklet.port.onmessage = ({ data }) => {
      if (!stopped) emit(data);
    };
    worklet.onprocessorerror = () => {
      stop();
      fail(new Error('Microphone processing stopped. Reconnect to try again.'));
    };
    for (const track of stream.getTracks())
      track.onended = () => {
        if (!stopped) {
          stop();
          fail(new Error('The microphone was disconnected.'));
        }
      };
    source.connect(worklet);
    worklet.connect(ctx.destination); // Processor only emits silence to speakers.
    return stop;
  } catch (e) {
    stop();
    throw e;
  }
}
export async function listen({ provider, onPartial, onFinal, onError, signal }) {
  const url = new URL('/api/voice/listen', location.href);
  url.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:';
  url.searchParams.set('provider', provider);
  const socket = new WebSocket(url);
  let closed = false,
    ready = false,
    accept,
    reject;
  const wait = new Promise((ok, no) => {
    accept = ok;
    reject = no;
  });
  const timer = setTimeout(() => fail(new Error('Speech recognition timed out.')), 14000);
  function close() {
    if (closed) return;
    closed = true;
    clearTimeout(timer);
    if (!ready) reject(new DOMException('Cancelled', 'AbortError'));
    if (socket.readyState < 2) socket.close();
  }
  function fail(e) {
    if (closed) return;
    if (!ready) reject(e);
    else onError(e);
    close();
  }
  signal.addEventListener('abort', close, { once: true });
  if (signal.aborted) close();
  socket.onmessage = ({ data }) => {
    if (closed) return;
    let event;
    try {
      event = JSON.parse(data);
    } catch {
      return fail(new Error('Invalid recognition data.'));
    }
    if (event.kind === 'ready') {
      ready = true;
      clearTimeout(timer);
      accept();
    }
    if (event.kind === 'partial') onPartial(event.text || '');
    if (event.kind === 'final') onFinal(event.text || '', event.latencyMs);
    if (event.kind === 'error') fail(new Error(event.text || 'Speech recognition unavailable.'));
  };
  socket.onerror = () =>
    fail(new Error('Cannot reach the speech service. Check the provider and connect again.'));
  socket.onclose = () => fail(new Error('Voice input disconnected. Review the transcript before resuming.'));
  await wait;
  function send(data) {
    if (closed || !ready) return;
    if (socket.readyState !== 1 || socket.bufferedAmount > 96000) {
      fail(new Error('Microphone audio fell behind. Reconnect to avoid stale audio.'));
      return;
    }
    socket.send(data);
  }
  return { send, commit: () => send('{"kind":"commit"}'), clear: () => send('{"kind":"clear"}'), close };
}
export function inputRMS(data) {
  const values = new Int16Array(data);
  let squares = 0;
  for (const n of values) squares += n * n;
  return values.length ? Math.sqrt(squares / values.length) / 32768 : 0;
}
export function detector({ send, onStart, onStop, playing }) {
  let buffer = [],
    talking = false,
    high = 0,
    quiet = 0,
    frames = 0,
    floor = 0.003;
  function finish() {
    if (!talking) return;
    talking = false;
    high = 0;
    quiet = 0;
    frames = 0;
    buffer = [];
    onStop();
  }
  function sample(data, level = inputRMS(data)) {
    const threshold = Math.max(playing() ? 0.026 : 0.012, Math.min(0.075, floor * 3));
    const voiced = level > threshold;
    if (!talking) {
      if (!voiced) floor = 0.975 * floor + 0.025 * level;
      high = voiced ? high + 1 : 0;
      buffer.push(data);
      if (buffer.length > 7) buffer.shift();
      if (high >= 3) {
        talking = true;
        frames = buffer.length;
        onStart();
        for (const b of buffer) send(b);
        buffer = [];
      }
    } else {
      send(data);
      frames++;
      quiet = voiced ? 0 : quiet + 1;
      if (quiet >= 18 || frames >= 1450) finish();
    }
    return level;
  }
  return { sample, finish, active: () => talking };
}
// MP3 previews / hosted replies stream into a SourceBuffer when available.
// WAV and unsupported codecs use the platform decoder on the whole utterance.
export async function playReply(ctx, res, signal, onPlaying, destination = ctx.destination) {
  const type = (res.headers.get('Content-Type') || '').split(';')[0];
  const stream = type === 'audio/mpeg' && window.MediaSource?.isTypeSupported?.(type);
  if (!stream) {
    const data = await res.arrayBuffer();
    if (signal.aborted) return;
    const decoded = await ctx.decodeAudioData(data);
    if (signal.aborted) return;
    const source = ctx.createBufferSource();
    source.buffer = decoded;
    source.connect(destination);
    await new Promise((resolve) => {
      source.onended = resolve;
      signal.addEventListener(
        'abort',
        () => {
          source.stop();
          resolve();
        },
        { once: true },
      );
      source.start();
      onPlaying();
    });
    source.disconnect();
    return;
  }
  const audio = new Audio(),
    media = new MediaSource(),
    url = URL.createObjectURL(media);
  const wait = (type) =>
    new Promise((resolve, reject) => {
      function cleanup() {
        signal.removeEventListener('abort', end);
        type[0].removeEventListener(type[1], end);
        type[0].removeEventListener('error', bad);
      }
      function end() {
        cleanup();
        resolve();
      }
      function bad() {
        cleanup();
        reject(new Error('Audio playback failed.'));
      }
      type[0].addEventListener(type[1], end);
      type[0].addEventListener('error', bad);
      signal.addEventListener('abort', end, { once: true });
      if (signal.aborted) end();
    });
  let route;
  try {
    if (destination !== ctx.destination && ctx.createMediaElementSource) {
      try {
        route = ctx.createMediaElementSource(audio);
        route.connect(destination);
      } catch {
        // Keep direct playback on engines without a media-element audio tap.
        route?.connect(ctx.destination);
      }
    }
    audio.src = url;
    await wait([media, 'sourceopen']);
    if (signal.aborted) return;
    const source = media.addSourceBuffer(type);
    const reader = res.body.getReader();
    let started = false;
    while (!signal.aborted) {
      const { done, value } = await reader.read();
      if (done) break;
      source.appendBuffer(value);
      await wait([source, 'updateend']);
      if (!started && source.buffered.length) {
        started = true;
        audio.onplaying = onPlaying;
        audio.play().catch(() => {
          audio.dispatchEvent(new Event('error'));
        });
      }
    }
    if (signal.aborted) return;
    if (!started) throw new Error('The provider returned no playable audio.');
    media.endOfStream();
    if (!audio.ended) await wait([audio, 'ended']);
  } finally {
    audio.pause();
    route?.disconnect();
    audio.removeAttribute('src');
    URL.revokeObjectURL(url);
  }
}
export function pcmPlayer(ctx, destination = ctx.destination, onPlayback = () => {}) {
  const sources = new Set();
  let next = 0;
  return {
    add({ buffer, sampleRate }) {
      const input = new Int16Array(buffer);
      if (!input.length) return;
      const audio = ctx.createBuffer(1, input.length, sampleRate),
        out = audio.getChannelData(0);
      for (let i = 0; i < input.length; i++) out[i] = input[i] / 32768;
      const source = ctx.createBufferSource();
      source.buffer = audio;
      source.connect(destination);
      sources.add(source);
      if (sources.size === 1) onPlayback(true);
      source.onended = () => {
        if (sources.delete(source) && sources.size === 0) onPlayback(false);
        source.disconnect();
      };
      next = Math.max(ctx.currentTime, next);
      source.start(next);
      next += audio.duration;
    },
    stop() {
      for (const source of sources) source.stop();
      sources.clear();
      onPlayback(false);
      next = 0;
    },
    playing() {
      return Boolean(sources.size);
    },
  };
}
