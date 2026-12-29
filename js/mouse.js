// The mouse, for screen.js. tell gets events as layers/os/layout.wa has them: SE_MOVE, SE_TURN, SE_BUTTON, SE_WHEEL & SE_MOUSE
const [MOVE, TURN, BUTTON, WHEEL, MOUSE] = [3, 4, 5, 6, 9];
const [SEEN, HIDDEN, HELD] = [0, 1, 2];
// Linux's numbers, by the bits of the browser's buttons
const BUTTONS = [0x110, 0x111, 0x112, 0x113, 0x114];

// box is all there is around the canvas. canvas() & size() give it, & its pixels while it's shown. changed(true) is called when a click will hold it
export function mouse(box, canvas, size, tell, changed) {
  // how the program wants it
  let want = SEEN;
  let held = false;
  let down = 0;
  // the click that takes hold isn't given to the program, & neither is what was down when the page lost the focus
  let skip = false;
  // what wasn't told yet: a place, or how far it went. What's less than a whole step stays
  let place = null;
  let turn = [0, 0];
  let wheel = [0, 0];
  let due = 0;

  const whole = (kind, sum) => {
    const [x, y] = sum.map(Math.trunc);
    if (!x && !y) return;
    sum[0] -= x;
    sum[1] -= y;
    tell(kind, x, y);
  };
  function flush() {
    cancelAnimationFrame(due);
    due = 0;
    if (place) tell(MOVE, ...place);
    place = null;
    whole(TURN, turn);
    whole(WHEEL, wheel);
  }
  // once a frame, or k1's worker wakes a thousand times a second
  const soon = () => (due ||= requestAnimationFrame(flush));

  function look() {
    canvas().style.cursor = want === HIDDEN ? "none" : "";
    changed(want === HELD && !held);
  }
  function buttons(now) {
    if (skip) {
      if (!now) skip = false;
      return;
    }
    if (now === down) return;
    flush();
    BUTTONS.forEach((code, i) => {
      const bit = 1 << i;
      if ((now ^ down) & bit) tell(BUTTON, code, +!!(now & bit));
    });
    down = now;
  }
  function take() {
    skip = true;
    // without the computer's acceleration, where that can be had
    const ask = (how) => Promise.resolve(canvas().requestPointerLock(how));
    ask({ unadjustedMovement: true })
      .catch((e) => {
        if (e.name === "NotSupportedError") return ask();
        throw e;
      })
      .catch((e) => console.info(`the mouse can't be held: ${e.message}`));
  }

  function point(e) {
    if (!size() || !e.isPrimary) return;
    e.preventDefault();
    if (e.type === "pointerdown") {
      canvas().focus();
      if (want === HELD && !held) return take();
      if (!held) box.setPointerCapture(e.pointerId);
    }
    if (held) {
      turn[0] += e.movementX;
      turn[1] += e.movementY;
      soon();
    } else {
      const r = canvas().getBoundingClientRect();
      const [w, h] = size();
      const x = Math.floor(((e.clientX - r.left) * w) / r.width);
      const y = Math.floor(((e.clientY - r.top) * h) / r.height);
      const inside = x >= 0 && y >= 0 && x < w && y < h;
      if (!inside && !down) return;
      place = [x, y];
      soon();
    }
    buttons(e.type === "pointercancel" ? 0 : e.buttons);
  }
  for (const t of ["pointerdown", "pointermove", "pointerup", "pointercancel"])
    box.addEventListener(t, point);
  box.addEventListener(
    "wheel",
    (e) => {
      if (!size()) return;
      e.preventDefault();
      // unlike deltaY this has the same unit in all browsers: 120 is a notch, & up is more
      wheel[0] -= e.wheelDeltaX;
      wheel[1] -= e.wheelDeltaY;
      soon();
    },
    { passive: false },
  );
  // no menu, & the buttons at the side don't go to another page
  for (const t of ["contextmenu", "auxclick", "mousedown", "mouseup"])
    box.addEventListener(t, (e) => size() && e.preventDefault());
  document.addEventListener("pointerlockchange", () => {
    const now = document.pointerLockElement === canvas();
    if (now === held) return;
    buttons(0);
    flush();
    held = now;
    // the user let go of it. The program has to ask again
    if (!held && want === HELD) want = SEEN;
    if (held && want !== HELD) return document.exitPointerLock();
    tell(MOUSE, held ? HELD : want, 0);
    look();
  });

  return {
    held: () => held,
    show: look,
    want(how) {
      want = how;
      look();
      if (how === HELD) {
        if (held) tell(MOUSE, HELD, 0);
      } else if (held) document.exitPointerLock();
      else tell(MOUSE, how, 0);
    },
    // the program heard that no button is down
    rest() {
      skip ||= !!down;
      down = 0;
      place = null;
    },
    hide() {
      if (held) document.exitPointerLock();
    },
  };
}
