// Gamepads, for screen.js. A browser only says how they are now, so it's asked at each frame, & this tells what changed.
// tell gets events as layers/os/layout.wa has them: SE_PAD, SE_PADBUTTON & SE_AXIS
const [PAD, BUTTON, AXIS] = [10, 11, 12];

// Linux's numbers, in the order of the browser's "standard" layout
const BUTTONS = [
  0x130, 0x131, 0x134, 0x133, 0x136, 0x137, 0x138, 0x139, 0x13a, 0x13b, 0x13d,
  0x13e, 0x220, 0x221, 0x222, 0x223, 0x13c,
];
const STICKS = [0, 1, 3, 4];
// triggers are buttons there, which say how far they are
const TRIGGERS = [
  [6, 2],
  [7, 5],
];
const MOST = 32767;
// less than this isn't told, or one that lies on the table never stops
const STEP = 128;

export function pads(tell) {
  // each has the browser's number for it, & what was told last
  const slots = [null, null, null, null];
  const unknown = new Set();

  function rest() {
    for (const s of slots) {
      if (!s) continue;
      s.down = [];
      s.at = [0, 0, 0, 0, 0, 0];
    }
  }
  return {
    any: () => slots.some(Boolean),
    // the program heard that nothing is pressed
    rest,
    // another program may have the screen, so it hears of all
    again() {
      rest();
      slots.forEach((s, n) => tell(PAD, n, +!!s));
    },
    // list is what getGamepads gives
    look(list) {
      const here = [...list].filter((p) => p?.connected);
      slots.forEach((s, n) => {
        if (!s || here.some((p) => p.index === s.index)) return;
        slots[n] = null;
        tell(PAD, n, 0);
      });
      for (const p of here) {
        if (p.mapping !== "standard") {
          if (!unknown.has(p.id))
            console.info(`the browser doesn't know this gamepad's layout: ${p.id}`);
          unknown.add(p.id);
          continue;
        }
        let n = slots.findIndex((s) => s?.index === p.index);
        if (n < 0) {
          // its own number, if that's free
          n = slots[p.index] === null ? p.index : slots.indexOf(null);
          if (n < 0) continue;
          slots[n] = { index: p.index, down: [], at: [0, 0, 0, 0, 0, 0] };
          tell(PAD, n, 1);
        }
        const { down, at } = slots[n];
        const which = n << 16;
        const axis = (a, part) => {
          const v = Math.round(Math.max(-1, Math.min(1, part ?? 0)) * MOST);
          if (v === at[a]) return;
          if (Math.abs(v - at[a]) < STEP && v && Math.abs(v) < MOST) return;
          at[a] = v;
          tell(AXIS, which | a, v);
        };
        STICKS.forEach((a, i) => axis(a, p.axes[i]));
        for (const [b, a] of TRIGGERS) axis(a, p.buttons[b]?.value);
        BUTTONS.forEach((code, i) => {
          const on = !!p.buttons[i]?.pressed;
          if (on === !!down[i]) return;
          down[i] = on;
          tell(BUTTON, which | code, +on);
        });
      }
    },
  };
}
