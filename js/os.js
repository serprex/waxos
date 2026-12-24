// What kernel.js, which has os/ & so all files & processes, & proc.js, which runs programs, both need.
// A program's call is a message from its worker. The worker then sleeps on ctl, the few words it shares with the kernel, till
// it's answered. A call's args, & what they point to, are in a buffer they also share: it's only ever used by one of them,
// the kernel from when it gets the message to when it answers

// ctl: the call's state, its result, & how many bytes were put in a buffer it gave. Then whether there's a signal to take
export const STATE = 0;
export const RES = 1;
export const USED = 2;
export const SIG = 3;

// The buffer: the args, 8 bytes each, what's of a fixed size, & the rest
export const FIXED = 192;
export const DATA = 512;

// a call's state
export const DONE = 0;
export const WAIT = 1;
export const GONE = 2;
export const EXEC = 3;

// Fills b with random bytes. 64K is the most getRandomValues gives at once
export function random(b) {
  for (let k = 0; k < b.length; k += 65536)
    crypto.getRandomValues(b.subarray(k, k + 65536));
  return b;
}

// the bytes of a string with one char for each
export function bytes(s) {
  const b = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) b[i] = s.charCodeAt(i);
  return b;
}

export function text(b) {
  let s = "";
  for (let i = 0; i < b.length; i += 8192)
    s += String.fromCharCode.apply(null, b.subarray(i, i + 8192));
  return s;
}
