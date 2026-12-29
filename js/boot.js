// The worker that runs k1 for the page, with the layer named after the ? in its URL. js/build.sh puts seed.js next to it.
// From the page it gets { start }, { size: [rows, cols] }, { line: bytes }, or keys, { eof }, { intr: signal } & { shown: bytes }, & gives
// { out: bytes }, { modes: [lines, echo, signals], chars }, { exit: status } & { error }. The page starts a new one to run it again
// For waxos.screen & waxos.sound, start has the canvas & whether there's sound, & it gets { window: [width, height] },
// { event: [kind, code, value] }, { ups } & { kill }, see SE_ & DV_ in layers/os/layout.wa. It gives { screen: [width, height] or null }, { mouse: how },
// { sound, port } & { unsound: n }
import { seed } from "./seed.js";

// with this many bytes not shown yet, k1 waits
const FULL = 1 << 18;
let unshown = 0;
let size = [0, 0];
// what was typed: bytes, or a number for a signal
const typed = [];

// k1 waits in go, till the time is over or something was heard
let go = null;
let over = false;
let heard = false;
let timer = 0;
function wake() {
  if (!go || !(over || heard) || unshown >= FULL) return;
  clearTimeout(timer);
  const f = go;
  go = null;
  heard = false;
  f();
}
const timeout = () => {
  over = true;
  wake();
};
// setTimeout can take 4 ms for 0
const soon = new MessageChannel();
soon.port1.onmessage = timeout;

// what happened to the screen & sound, which k1 takes one at a time: 4 numbers, see DV_
const happened = [];
const [SHOWN, EVENT, UPS, KILL, SOUND] = [1, 2, 3, 4, 5];
function tell(...e) {
  happened.push(e);
  heard = true;
  wake();
}

const ENODEV = 43;
let canvas = null;
let ctx = null;
let room = [0, 0];
// Shows k1's frame, see SC_ in layers/os/layout.wa
function screen(u8, op, a, b, c, d, e) {
  switch (op) {
    case 1:
      if (!canvas) return -ENODEV;
      ctx ??= canvas.getContext("2d", { alpha: false });
      canvas.width = a;
      canvas.height = b;
      postMessage({ screen: [a, b] });
      return 0;
    case 2:
      postMessage({ screen: null });
      // the next program starts with it seen
      postMessage({ mouse: 0 });
      return 0;
    case 3:
      postMessage({ screen: a ? [canvas.width, canvas.height] : null });
      return 0;
    case 4: {
      // made each time, as a view is gone when k1's memory grows
      const { width, height } = canvas;
      const dots = new Uint8ClampedArray(u8.buffer, a, width * height * 4);
      ctx.putImageData(new ImageData(dots, width, height), 0, 0, b, c, d, e);
      // a hidden tab has none of these, so then the program waits
      requestAnimationFrame(() => tell(SHOWN, 0, 0, 0));
      return 1;
    }
    case 5:
      new Uint32Array(u8.buffer, a, 4).set([...room, 0, 7]);
      return 0;
    case 6:
      postMessage({ mouse: a });
      return 0;
  }
  return -ENODEV;
}

let audio = false;
// for each sound its port to sound.js, & how many frames there's room for, were sent, were played & were silent
const sounds = [];
// see SN_
function sound(u8, op, s, a, b, c) {
  const x = sounds[s];
  switch (op) {
    case 1: {
      if (!audio) return -ENODEV;
      const { port1, port2 } = new MessageChannel();
      // we only hear each 10 ms that some was played, & k1 is as late again
      const room = Math.max(c, Math.ceil(a / 25));
      const x = { port: port1, channels: b, room, sent: 0, played: 0, silent: 0 };
      sounds[s] = x;
      port1.onmessage = ({ data }) => {
        [x.played, x.silent] = data;
        tell(SOUND, 0, 0, 0);
      };
      postMessage({ sound: { n: s, rate: a, channels: b }, port: port2 }, [
        port2,
      ]);
      return room;
    }
    case 2:
      x.port.postMessage({ close: true });
      x.port.onmessage = null;
      postMessage({ unsound: s });
      return 0;
    case 3:
      x.port.postMessage({ go: a });
      return 0;
    case 4: {
      const size = 2 * x.channels;
      if (!c) return Math.min(b, (x.room - (x.sent - x.played)) * size);
      const m = new Int16Array(u8.slice(a, a + b).buffer);
      x.sent += b / size;
      x.port.postMessage(m, [m.buffer]);
      return b;
    }
    case 5:
      new Uint32Array(u8.buffer, a, 4).set([
        x.sent - x.played,
        x.played,
        x.silent,
        0,
      ]);
      return 0;
  }
  return -ENODEV;
}

const host = {
  screen,
  sound,
  device: () => happened.shift(),
  write(_fd, b) {
    unshown += b.length;
    postMessage({ out: b });
  },
  read(n) {
    const b = typed.shift();
    if (b === undefined) return new Uint8Array(0);
    if (b.length > n) typed.unshift(b.subarray(n));
    return typeof b === "number" ? b : b.subarray(0, n);
  },
  wait: (ms) =>
    new Promise((f) => {
      go = f;
      over = false;
      if (heard) wake();
      else if (ms > 0) timer = setTimeout(timeout, ms);
      else soon.port2.postMessage(0);
    }),
  // the page does the lines
  tty: () => 2,
  modes: (modes, chars) => postMessage({ modes, chars }),
  size: () => size,
  quit: (status) => postMessage({ exit: status }),
};

async function start() {
  const file = location.search.slice(1) + ".tape.gz";
  const r = await fetch(file);
  if (!r.ok) throw new Error(`${file}: ${r.status}`);
  let b = new Uint8Array(await r.arrayBuffer());
  // some servers unpack it on the way
  if (b[0] === 0x1f)
    b = new Uint8Array(
      await new Response(
        new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip")),
      ).arrayBuffer(),
    );
  await seed(b, host);
}

onmessage = ({ data: m }) => {
  if (m.start) {
    ({ canvas, audio } = m);
    return void start().catch((e) =>
      postMessage({ error: String(e.message ?? e) }),
    );
  }
  if (m.event) return tell(EVENT, ...m.event);
  if (m.ups) return tell(UPS, 0, 0, 0);
  if (m.kill) return tell(KILL, 0, 0, 0);
  if (m.window) return void (room = m.window);
  if (m.line) typed.push(m.line);
  else if (m.eof) typed.push(0);
  else if (m.intr) typed.push(m.intr);
  else if (m.size) size = m.size;
  else if (m.shown) {
    unshown -= m.shown;
    return wake();
  }
  heard = true;
  wake();
};
