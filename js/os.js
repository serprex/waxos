// What kernel.js, which has layers/os/ & so all files & processes, & proc.js, which runs programs, both need.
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

// WASI's numbers for errors
export const ERRNO = {
  E2BIG: 1,
  EACCES: 2,
  EADDRINUSE: 3,
  EADDRNOTAVAIL: 4,
  EAFNOSUPPORT: 5,
  EAGAIN: 6,
  EBADF: 8,
  EBUSY: 10,
  ECONNABORTED: 13,
  ECONNREFUSED: 14,
  ECONNRESET: 15,
  EDESTADDRREQ: 17,
  EEXIST: 20,
  EFBIG: 22,
  EHOSTUNREACH: 23,
  EINPROGRESS: 26,
  EINTR: 27,
  EINVAL: 28,
  EIO: 29,
  EISCONN: 30,
  EISDIR: 31,
  ELOOP: 32,
  EMFILE: 33,
  EMLINK: 34,
  EMSGSIZE: 35,
  ENAMETOOLONG: 37,
  ENETDOWN: 38,
  ENETUNREACH: 40,
  ENFILE: 41,
  ENOBUFS: 42,
  ENODEV: 43,
  ENOENT: 44,
  ENOMEM: 48,
  ENOSPC: 51,
  ENOSYS: 52,
  ENOTCONN: 53,
  ENOTDIR: 54,
  ENOTEMPTY: 55,
  ENOTSUP: 58,
  ENXIO: 60,
  EOVERFLOW: 61,
  EPERM: 63,
  EPIPE: 64,
  EROFS: 69,
  ESPIPE: 70,
  ETIMEDOUT: 73,
  ETXTBSY: 74,
  EXDEV: 75,
};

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
