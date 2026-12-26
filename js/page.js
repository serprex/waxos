// The terminal. While programs read whole lines, the line being typed is an editable span after the output, & goes to
// k1 (in boot.js) on enter. A program that takes each key, as vi, gets them as they're typed
import { Term } from "./term.js";
import { screen as screens, sound as sounds } from "./screen.js";

const term = document.getElementById("term");
const out = document.getElementById("out").firstChild;
// what can still change: the last line, or a full-screen program's rows
const live = document.getElementById("live");
const input = document.getElementById("in");
// how much output is kept
const KEEP = 200000;

// the worker that runs k1
let kernel = null;
const tell = (m, move) => kernel?.postMessage(m, move);
// what programs draw on & play, in place of the terminal
const dots = screens(
  document.getElementById("screen"),
  document.getElementById("end"),
  document.getElementById("hint"),
  tell,
  () => input.focus(),
);
const audio = sounds();
let layer = "";
let running = false;
const screen = new Term();
// the terminal's modes: whole lines, echo & signals
let modes = [1, 1, 1];
// its characters by number, 0 for one that's off, & their places. They're in the order of TT_CHARS in os/layout.wa
const CHARS = [4, 0, 127, 3, 21, 1, 28, 17, 19, 26, 0];
let chars = CHARS;
const [EOF, EOL, ERASE, INTR, KILL, QUIT, SUSP] = [0, 1, 2, 3, 4, 6, 9];

// Adds text to the output & draws what changed
function show(s) {
  const end = term.scrollHeight - term.scrollTop - term.clientHeight < 40;
  screen.write(s);
  const { done, cleared, rows } = screen.take();
  if (cleared) out.data = "";
  out.appendData(done);
  // after deleteData Firefox takes seconds to lay it out
  if (out.length > KEEP * 1.5)
    out.data = out.data.slice(out.data.indexOf("\n", out.length - KEEP) + 1);
  const nodes = [];
  rows.forEach((parts, i) => {
    if (i) nodes.push("\n");
    for (const [text, a, cursor] of parts) {
      if (!a && !cursor) {
        nodes.push(text);
        continue;
      }
      const e = document.createElement("span");
      e.textContent = text;
      e.className = [
        cursor && "cursor",
        a & 2 && "bold",
        a & 16 && "under",
        a & 128 && "standout",
      ]
        .filter(Boolean)
        .join(" ");
      nodes.push(e);
    }
  });
  live.replaceChildren(...nodes);
  if (end) term.scrollTop = term.scrollHeight;
}

function setModes(m, c) {
  flush();
  modes = m;
  chars = c;
  // the editable span stays, to have the focus & a phone's keyboard, but the cursor is drawn
  if (!m[0]) set("");
  input.classList.toggle("raw", !m[0]);
  screen.setRaw(!m[0]);
  show("");
}

// how many rows & columns there's room for
function measure() {
  const e = document.createElement("span");
  e.textContent = "x".repeat(100);
  e.style.whiteSpace = "pre";
  term.append(e);
  const { width, height } = e.getBoundingClientRect();
  e.remove();
  const css = getComputedStyle(term);
  const cols = Math.floor(
    (term.clientWidth -
      parseFloat(css.paddingLeft) -
      parseFloat(css.paddingRight)) /
      (width / 100),
  );
  const line = parseFloat(css.lineHeight) || height;
  const rows = Math.floor(
    (term.clientHeight -
      parseFloat(css.paddingTop) -
      parseFloat(css.paddingBottom)) /
      line,
  );
  screen.size(rows, cols);
  kernel?.postMessage({ size: [screen.rows, screen.cols] });
}

// output is shown a few times a second at most, as a program can write faster than we can draw
let queue = [];
let timer = 0;
let utf8 = new TextDecoder();
function flush() {
  timer = 0;
  let s = "";
  let n = 0;
  for (const b of queue) {
    s += utf8.decode(b, { stream: true });
    n += b.length;
  }
  queue = [];
  show(s);
  if (n) kernel.postMessage({ shown: n });
}

function start() {
  kernel?.terminate();
  kernel = new Worker("boot.js?" + layer, { type: "module" });
  kernel.onerror = (e) =>
    stopped(`waxos: ${e.message ?? "a script didn't load"}`);
  kernel.onmessage = ({ data: m }) => {
    if (m.out) {
      queue.push(m.out);
      timer ||= setTimeout(flush, 16);
    } else if (m.modes) setModes(m.modes, m.chars);
    else if (m.screen !== undefined) dots.show(m.screen);
    else if (m.mouse !== undefined) dots.mouse(m.mouse);
    else if (m.sound) audio.open(m.sound, m.port);
    else if (m.unsound !== undefined) audio.close(m.unsound);
    else if (m.exit !== undefined) stopped(`ended with status ${m.exit}`);
    else if (m.error) stopped(`waxos: ${m.error}`);
  };
  running = true;
  measure();
  dots.measure();
  const canvas = dots.canvas();
  tell({ start: true, canvas, audio: audio.can() }, [canvas]);
}

function stopped(why) {
  dots.show(null);
  audio.closeAll();
  setModes([1, 1, 1], CHARS);
  running = false;
  show(`\n[${why}. Enter starts it again, with none of the files you made]\n`);
}

function send(line) {
  show(line + "\n");
  if (running)
    kernel.postMessage({ line: new TextEncoder().encode(line + "\n") });
}

const history = [];
let at = 0;
// what was typed before going back in history
let draft = "";

// focus alone puts no cursor in an empty span in Firefox, so it's placed too
function set(s) {
  input.textContent = s;
  input.focus();
  getSelection().selectAllChildren(input);
  getSelection().collapseToEnd();
}

function enter() {
  const s = input.textContent.replace(/\n$/, "");
  set("");
  if (!running) {
    show("\n");
    if (layer) start();
    return;
  }
  // pasted text can have more than one line
  for (const line of s.split("\n")) {
    if (line.trim() && history.at(-1) !== line) history.push(line);
    send(line);
  }
  at = history.length;
  term.scrollTop = term.scrollHeight;
}

// enter comes as one of these, also from a phone's keyboard
input.addEventListener("beforeinput", (e) => {
  if (!modes[0]) {
    // letters, a phone's too. A composed one comes at its end
    if (e.isComposing) return;
    e.preventDefault();
    if (e.inputType === "insertParagraph" || e.inputType === "insertLineBreak")
      keys("\n");
    else if (e.inputType === "deleteContentBackward") keys("\x7f");
    else keys(e.data ?? e.dataTransfer?.getData("text/plain") ?? "");
    return;
  }
  if (e.inputType === "insertParagraph" || e.inputType === "insertLineBreak") {
    e.preventDefault();
    enter();
  }
});

input.addEventListener("compositionend", (e) => {
  if (modes[0]) return;
  keys(e.data);
  input.textContent = "";
});

function keys(s) {
  if (s && running) kernel.postMessage({ line: new TextEncoder().encode(s) });
}

// what the other keys send
const KEYS = {
  Enter: "\n",
  Backspace: "\x7f",
  Tab: "\t",
  Escape: "\x1b",
  ArrowUp: "\x1b[A",
  ArrowDown: "\x1b[B",
  ArrowRight: "\x1b[C",
  ArrowLeft: "\x1b[D",
  Home: "\x1b[H",
  End: "\x1b[F",
  Insert: "\x1b[2~",
  Delete: "\x1b[3~",
  PageUp: "\x1b[5~",
  PageDown: "\x1b[6~",
};
// what key e sends with ctrl, if anything
function ctrl(e) {
  if (!e.ctrlKey || e.altKey || e.metaKey) return "";
  if (e.shiftKey ? !/^[\^_]$/.test(e.key) : !/^[a-z[\]\\^_]$/i.test(e.key))
    return "";
  return String.fromCharCode(e.key.toUpperCase().charCodeAt(0) & 31);
}

// whether s, what a key sends, is the character at place i
const is = (s, i) => !!chars[i] && s === String.fromCharCode(chars[i]);

// the signal s is for, when the modes say so, or 0
const signalOf = (s) =>
  modes[2]
    ? (is(s, INTR) && 2) || (is(s, QUIT) && 3) || (is(s, SUSP) && 20) || 0
    : 0;

// what a key sends that isn't text
const typed = (e) => KEYS[e.key] ?? ctrl(e);
// the same, but text too
const byte = (e) =>
  typed(e) ||
  (e.key.length === 1 && !e.ctrlKey && !e.altKey && !e.metaKey ? e.key : "");

// a key for a program that takes each
function rawKey(e) {
  const n = signalOf(byte(e));
  const s = typed(e);
  // with text selected, ^C is copy
  if ((!s && !n) || (s === "\x03" && !getSelection().isCollapsed)) return;
  e.preventDefault();
  if (!n) keys(s);
  else if (running) kernel.postMessage({ intr: n });
}

// how a control character looks
const caret = (s) =>
  s < " " || s === "\x7f" ? "^" + String.fromCharCode(s.charCodeAt(0) ^ 64) : s;

input.addEventListener("keydown", (e) => {
  if (e.isComposing) return;
  if (!modes[0]) return rawKey(e);
  const many = input.textContent.includes("\n");
  const s = byte(e);
  const n = signalOf(s);
  // with text selected, ^C is copy. With text typed, ^Z is undo
  if (
    n &&
    (s !== "\x03" || getSelection().isCollapsed) &&
    (s !== "\x1a" || !input.textContent)
  ) {
    show(`${input.textContent}${caret(s)}\n`);
    set("");
    at = history.length;
    if (running) kernel.postMessage({ intr: n });
  } else if (n) return;
  else if (is(s, EOF)) {
    if (!input.textContent && running) kernel.postMessage({ eof: true });
  } else if (is(s, KILL)) set("");
  else if (is(s, EOL)) {
    const line = input.textContent + s;
    set("");
    show(line.slice(0, -1) + caret(s));
    if (running) kernel.postMessage({ line: new TextEncoder().encode(line) });
  } else if (is(s, ERASE) && e.key !== "Backspace")
    set([...input.textContent].slice(0, -1).join(""));
  // keeps the line with the prompt
  else if (s === "\x0c") out.data = "";
  else if (e.key === "ArrowUp" && !many) {
    if (!at) return;
    if (at === history.length) draft = input.textContent;
    set(history[--at]);
  } else if (e.key === "ArrowDown" && !many) {
    if (at >= history.length) return;
    at++;
    set(at === history.length ? draft : history[at]);
  } else return;
  e.preventDefault();
});

// a click anywhere puts the cursor on the line, unless it selected something
term.addEventListener("click", (e) => {
  if (getSelection().isCollapsed && !input.contains(e.target))
    set(input.textContent);
});

// what to try in each layer
const TRY = {
  posix: "ls /bin    date    awk 'BEGIN { print 2 ^ 10 }'    sh /test/run.sh",
  "posix-upe": "man vi    vi notes    set -o vi    sleep 9 & jobs",
  "posix-c-dev":
    "echo 'int puts(const char *); int main(void) { puts(\"hi\"); }' >a.c; c17 a.c && ./a.out",
  "posix-xsi-dev": "cal    cal 9 1752    ls /bin | nl",
  waxwing: "wick    wick ls    man vi    cal",
  doom: "arrows, ctrl, space, shift & escape, or a mouse or gamepad",
  lua: "print(2 ^ 10)    for i = 1, 3 do print(i) end    os.exit()",
  luwa: "print(2 ^ 10)",
};

// Fills the menu, & sets the layer to run: ?layer= in the page's URL, or the first.
// Picking another loads the page again, as that stops everything the old one had
async function pick() {
  const r = await fetch("layers", { cache: "no-cache" });
  if (!r.ok) throw new Error(`layers: ${r.status}`);
  const names = (await r.text()).split("\n").filter(Boolean);
  const asked = new URLSearchParams(location.search).get("layer");
  layer = names.includes(asked) ? asked : names[0];
  const menu = document.getElementById("layer");
  menu.replaceChildren(
    ...names.map((n) => new Option(n, n, n === layer, n === layer)),
  );
  menu.addEventListener(
    "change",
    () => (location.search = "?layer=" + menu.value),
  );
  document.getElementById("pick").hidden = names.length < 2;
}

async function main() {
  out.data = "";
  // the page had one of these before, which would still be there
  navigator.serviceWorker?.getRegistration().then((r) => r?.unregister());
  if (!WebAssembly.Suspending) {
    show(
      "waxos needs a browser with WebAssembly's JavaScript Promise Integration, which this one doesn't have.\n",
    );
    return;
  }
  await pick();
  show(
    `waxos's ${layer} layer, running in this page. Files are kept until it's closed or reloaded.\n`,
  );
  if (TRY[layer]) show(`Try: ${TRY[layer]}\n`);
  show("\n");
  addEventListener("resize", measure);
  start();
  set("");
}

main().catch((e) => show(`waxos: ${e.message ?? e}\n`));
