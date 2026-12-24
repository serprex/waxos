// The worker that runs k1 for the page, with the layer named after the ? in its URL. js/build.sh puts seed.js next to it.
// From the page it gets { start }, { size: [rows, cols] }, { line: bytes }, or keys, { eof }, { intr: signal } & { shown: bytes }, & gives
// { out: bytes }, { modes: [lines, echo, signals], chars }, { exit: status } & { error }. The page starts a new one to run it again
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

const host = {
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
  if (m.start)
    return void start().catch((e) =>
      postMessage({ error: String(e.message ?? e) }),
    );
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
