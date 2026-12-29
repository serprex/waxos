// The page's part of waxos.screen & waxos.sound: the canvas, keys, the mouse & gamepads while it's shown, & the browser's sound.
// k1's worker draws & sends samples by itself, see boot.js
import { mouse as mice } from "./mouse.js";
import { pads as gamepads } from "./pad.js";

// see SE_ in layers/os/layout.wa
const [KEY, TEXT] = [1, 2];

// Linux's number for each key, by its place on the keyboard
const KEYS = Object.fromEntries(
  [
    [1, "Escape"],
    ...[..."1234567890"].map((c, i) => [2 + i, "Digit" + c]),
    [12, "Minus Equal Backspace Tab"],
    [16, "KeyQ KeyW KeyE KeyR KeyT KeyY KeyU KeyI KeyO KeyP BracketLeft"],
    [27, "BracketRight Enter ControlLeft KeyA KeyS KeyD KeyF KeyG KeyH KeyJ"],
    [37, "KeyK KeyL Semicolon Quote Backquote ShiftLeft Backslash KeyZ KeyX"],
    [46, "KeyC KeyV KeyB KeyN KeyM Comma Period Slash ShiftRight"],
    [55, "NumpadMultiply AltLeft Space CapsLock F1 F2 F3 F4 F5 F6 F7 F8 F9"],
    [68, "F10 NumLock ScrollLock Numpad7 Numpad8 Numpad9 NumpadSubtract"],
    [75, "Numpad4 Numpad5 Numpad6 NumpadAdd Numpad1 Numpad2 Numpad3 Numpad0"],
    [83, "NumpadDecimal"],
    [86, "IntlBackslash F11 F12 IntlRo"],
    [96, "NumpadEnter ControlRight NumpadDivide PrintScreen AltRight"],
    [102, "Home ArrowUp PageUp ArrowLeft ArrowRight End ArrowDown PageDown"],
    [110, "Insert Delete"],
    [117, "NumpadEqual"],
    [119, "Pause"],
    [121, "NumpadComma"],
    [124, "IntlYen MetaLeft MetaRight ContextMenu"],
  ].flatMap(([n, s]) => s.split(" ").map((c, i) => [c, n + i])),
);

// box is the element for the canvas, button ends the program, & hint is shown while a click holds the mouse. tell sends a message to the worker,
// & back is called once the terminal is
export function screen(box, button, hint, tell, back) {
  let canvas = null;
  // its width & height while it's shown
  let size = null;
  const event = (...e) => tell({ event: e });
  const mouse = mice(
    box,
    () => canvas,
    () => size,
    event,
    (click) => (hint.hidden = !size || !click),
  );

  const pads = gamepads(event);
  let looking = 0;
  function look() {
    looking = 0;
    if (!size) return;
    // as for keys, they're only heard in front
    if (document.hasFocus()) pads.look(navigator.getGamepads());
    if (pads.any()) looking = requestAnimationFrame(look);
  }
  const start = () => (looking ||= requestAnimationFrame(look));
  // an old browser, or a page without https, has none
  if (navigator.getGamepads) addEventListener("gamepadconnected", start);

  // as large as there's room for, by whole numbers if it can
  function fit() {
    if (!size) return;
    const dots = devicePixelRatio;
    const [w, h] = size;
    let n =
      Math.min(box.clientWidth / w, box.clientHeight / h) * dots;
    if (n > 1) n = Math.floor(n);
    canvas.style.width = `${(w * n) / dots}px`;
    canvas.style.height = `${(h * n) / dots}px`;
  }
  function measure() {
    tell({
      window: [box.clientWidth, box.clientHeight].map((n) =>
        Math.round(n * devicePixelRatio),
      ),
    });
    fit();
  }
  function show(s) {
    const was = size;
    size = s;
    box.classList.toggle("shown", !!s);
    button.hidden = !s;
    if (s) {
      fit();
      canvas.focus();
      mouse.show();
      pads.again();
      if (navigator.getGamepads) start();
    } else if (was) {
      hint.hidden = true;
      mouse.hide();
      back();
    }
  }

  function key(e) {
    if (!size) return;
    const down = e.type === "keydown";
    e.stopPropagation();
    if (down && e.ctrlKey && e.altKey && e.code === "Backspace")
      return tell({ kill: true });
    // the browser lets go of the mouse then, & the program hears of that
    if (e.code === "Escape" && mouse.held()) return;
    const code = KEYS[e.code];
    // what the browser does with the others stays
    if (!code) return;
    e.preventDefault();
    event(KEY, code, down ? (e.repeat ? 2 : 1) : 0);
    if (down && !e.ctrlKey && !e.altKey && !e.metaKey && [...e.key].length === 1)
      event(TEXT, 0, e.key.codePointAt(0));
  }
  // before the terminal has them
  addEventListener("keydown", key, true);
  addEventListener("keyup", key, true);
  function ups() {
    if (!size) return;
    mouse.rest();
    pads.rest();
    tell({ ups: true });
  }
  addEventListener("blur", ups);
  document.addEventListener("visibilitychange", ups);
  addEventListener("resize", measure);
  button.addEventListener("click", () => tell({ kill: true }));

  return {
    show,
    measure,
    mouse: mouse.want,
    // a new canvas, for a new worker: one can only be given away once
    canvas() {
      canvas = document.createElement("canvas");
      canvas.tabIndex = -1;
      box.replaceChildren(canvas);
      return canvas.transferControlToOffscreen();
    },
  };
}

// A context for each rate, which the browser turns into its own, & a node in there for each sound. It adds them up
export function sound() {
  const contexts = new Map();
  let nodes = new Map();

  function context(rate) {
    let c = contexts.get(rate);
    if (!c) {
      const x = new AudioContext({ sampleRate: rate });
      c = { x, ready: x.audioWorklet.addModule("sound.js") };
      contexts.set(rate, c);
    }
    // it can only start once there was a key or a click
    // resume does nothing when it runs, & suspend may still be on its way
    c.x.resume();
    return c;
  }
  function resume() {
    for (const { x } of contexts.values())
      if (x.state === "suspended" && [...nodes.values()].some((o) => o.x === x))
        x.resume();
  }
  addEventListener("keydown", resume, true);
  addEventListener("pointerdown", resume, true);

  return {
    can: () => !!globalThis.AudioWorkletNode,
    async open({ n, rate, channels }, port) {
      const mine = {};
      nodes.set(n, mine);
      const { x, ready } = context(rate);
      mine.x = x;
      await ready;
      // it may be closed already
      if (nodes.get(n) !== mine) return;
      mine.node = new AudioWorkletNode(x, "ring", {
        numberOfInputs: 0,
        outputChannelCount: [2],
        processorOptions: { channels },
      });
      mine.node.port.postMessage(port, [port]);
      mine.node.connect(x.destination);
    },
    close(n) {
      const mine = nodes.get(n);
      if (!mine) return;
      mine.node?.disconnect();
      nodes.delete(n);
      // one that plays nothing would still keep the computer's sound open
      if (![...nodes.values()].some((o) => o.x === mine.x)) mine.x.suspend();
    },
    closeAll() {
      for (const n of [...nodes.keys()]) this.close(n);
    },
  };
}
