// Tests ../pad.js with made up gamepads:  node js/test/pad.js
import assert from "node:assert";
import { pads } from "../pad.js";

const got = [];
const p = pads((kind, code, value) =>
  got.push(`${kind} ${code.toString(16)} ${value}`),
);
const is = (...want) => assert.deepEqual(got.splice(0), want);
const make = (index, mapping = "standard") => ({
  index,
  id: "made up",
  mapping,
  connected: true,
  axes: [0, 0, 0, 0],
  buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0 })),
});

const a = make(1);
p.again();
is("10 0 0", "10 1 0", "10 2 0", "10 3 0");
p.look([null, a]);
is("10 1 1");
// too little to tell, all the way, half a trigger, & two buttons
a.axes = [0.003, 0, -1, 0];
a.buttons[7] = { pressed: true, value: 0.5 };
a.buttons[2] = { pressed: true, value: 1 };
const pressed = ["12 10003 -32767", "12 10005 16384", "11 10134 1", "11 10139 1"];
p.look([null, a]);
is(...pressed);
p.look([null, a]);
is();
// what's still pressed when the page is in front again is told again
p.rest();
p.look([null, a]);
is(...pressed);
a.axes[2] = 0;
a.buttons[7] = { pressed: false, value: 0 };
p.look([null, a]);
is("12 10003 0", "12 10005 0", "11 10139 0");
// 4 at most, & none with an unknown layout
p.look([make(0), a, make(2), make(5, ""), make(3), make(4)]);
is("10 0 1", "10 2 1", "10 3 1");
p.look([null, a]);
is("10 0 0", "10 2 0", "10 3 0");
console.log("ok gamepads");
