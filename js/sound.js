// Plays the samples of one waxos.sound, in the browser's audio thread. boot.js, in k1's worker, sends them straight here, on the port that
// page.js passes on: Int16Arrays, { go: 0 or 1 } & { close }. It gets back [played, silent], in frames
class Ring extends AudioWorkletProcessor {
  constructor({ processorOptions: { channels } }) {
    super();
    this.channels = channels;
    // arrays that wait, & how far we are in the first
    this.queue = [];
    this.at = 0;
    this.go = 1;
    this.played = this.silent = this.told = 0;
    this.port.onmessage = ({ data: port }) => {
      this.k1 = port;
      port.onmessage = ({ data: m }) => {
        if (m.close) this.closed = true;
        else if (m.go !== undefined) this.go = m.go;
        else this.queue.push(m);
      };
    };
  }
  process(_, [out]) {
    if (this.closed) return false;
    if (!this.go) return true;
    const [left, right] = out;
    let i = 0;
    while (i < left.length && this.queue.length) {
      const b = this.queue[0];
      left[i] = b[this.at] / 32768;
      right[i++] = b[this.at + this.channels - 1] / 32768;
      this.at += this.channels;
      if (this.at >= b.length) {
        this.queue.shift();
        this.at = 0;
      }
    }
    this.played += i;
    if (this.played) this.silent += left.length - i;
    // each 10 ms, & at the end
    const n = this.played - this.told;
    if (n && (n >= sampleRate / 100 || !this.queue.length)) {
      this.told = this.played;
      this.k1.postMessage([this.played, this.silent]);
    }
    return true;
  }
}
registerProcessor("ring", Ring);
