// Run only after a per-session confirmation. GPT-Live and delegated cloud
// models can incur API charges. The Studio host keeps all provider keys.
export async function connectLive({
  room,
  deep,
  consent = false,
  session = 'director',
  job = '',
  voice = 'marin',
  provider = 'openai',
  onEvent = () => {},
  onPCM = () => {},
  onError = () => {},
  signal,
}) {
  if (!room || !deep || !consent)
    throw new Error('Confirm a room, review model and hosted voice before connecting.');
  if (signal?.aborted) throw new DOMException('Cancelled', 'AbortError');
  const endpoint = new URL('/api/voice/live', location.href);
  endpoint.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:';
  const socket = new WebSocket(endpoint);
  socket.binaryType = 'arraybuffer';
  let ready = false;
  let closing = false;
  let mutedOutput = false;
  let sampleRate = 24000;
  let resolveReady, rejectReady;
  const connected = new Promise((resolve, reject) => {
    resolveReady = resolve;
    rejectReady = reject;
  });
  const startup = setTimeout(() => fail('Voice connection timed out.'), 20000);
  function close() {
    if (closing) return;
    closing = true;
    clearTimeout(startup);
    if (!ready) rejectReady(new DOMException('Voice session closed', 'AbortError'));
    signal?.removeEventListener('abort', close);
    if (socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify({ kind: 'close' }));
    if (socket.readyState < WebSocket.CLOSING) socket.close(1000);
  }
  function fail(message) {
    if (closing) return;
    const err = new Error(message);
    if (!ready) rejectReady(err);
    close();
    if (ready) onError(err);
  }
  signal?.addEventListener('abort', close, { once: true });
  socket.onopen = () => {
    if (!closing)
      socket.send(
        JSON.stringify({ kind: 'start', room, deep, consent: true, session, job, voice, provider }),
      );
  };
  socket.onmessage = ({ data }) => {
    if (closing) return;
    if (data instanceof ArrayBuffer) {
      if (ready && !mutedOutput && data.byteLength % 2 === 0) onPCM({ buffer: data, sampleRate });
      return;
    }
    let event;
    try {
      event = JSON.parse(data);
    } catch {
      return fail('Invalid voice event.');
    }
    switch (event.kind) {
      case 'ready':
        clearTimeout(startup);
        ready = true;
        sampleRate = event.sampleRate || 24000;
        resolveReady();
        return;
      case 'error':
        if (event.lane !== 'deep') return fail(event.text || 'Voice connection ended.');
        break;
      case 'stale':
        mutedOutput = true;
        break;
      case 'playing':
        mutedOutput = false;
        return;
      case 'closed':
        return fail('The live session has ended. Reconnect to start another.');
    }
    onEvent(event);
  };
  socket.onclose = () => fail('Voice connection closed. Check the transcript before reconnecting.');
  socket.onerror = () => fail('Cannot reach live voice. Check your host connection and voice policy.');
  await connected;
  function transmit(data) {
    if (!closing && socket.readyState === WebSocket.OPEN) {
      if (socket.bufferedAmount > 64000)
        return fail('Voice stream fell behind. Reconnect to avoid replaying stale speech.');
      socket.send(data);
    }
  }
  return {
    send(pcm) {
      const bytes =
        pcm instanceof ArrayBuffer
          ? pcm
          : ArrayBuffer.isView(pcm)
            ? pcm.buffer.slice(pcm.byteOffset, pcm.byteOffset + pcm.byteLength)
            : null;
      if (!bytes || !bytes.byteLength || bytes.byteLength % 2) return;
      for (let start = 0; start < bytes.byteLength; start += 16384)
        transmit(bytes.slice(start, start + 16384));
    },
    commit() {
      transmit(JSON.stringify({ kind: 'commit' }));
    },
    interrupt() {
      mutedOutput = true;
      transmit(JSON.stringify({ kind: 'interrupt' }));
    },
    close,
  };
}
