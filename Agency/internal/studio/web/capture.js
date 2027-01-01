// Browser AudioWorklet. Emit 40 ms of signed, little-endian PCM per packet.
// Integrate sample area instead of dropping frames at 44.1 / 48 kHz.
class AgencyCapture extends AudioWorkletProcessor {
  constructor() {
    super();
    this.frame = new Int16Array(640);
    this.n = 0;
    this.ratio = sampleRate / 16000;
    this.rest = this.ratio;
    this.sum = 0;
  }
  process(inputs) {
    const mono = inputs[0]?.[0];
    if (!mono) return true;
    for (const sample of mono) {
      let left = 1;
      while (left > 1e-9) {
        const take = Math.min(this.rest, left);
        this.sum += sample * take;
        this.rest -= take;
        left -= take;
        if (this.rest <= 1e-9) {
          this.frame[this.n++] = Math.round(Math.max(-1, Math.min(1, this.sum / this.ratio)) * 32767);
          this.sum = 0;
          this.rest = this.ratio;
          if (this.n === this.frame.length) {
            this.port.postMessage(this.frame.buffer, [this.frame.buffer]);
            this.frame = new Int16Array(640);
            this.n = 0;
          }
        }
      }
    }
    return true;
  }
}
registerProcessor('agency-capture', AgencyCapture);
