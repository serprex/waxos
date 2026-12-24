// The computer's own files, for os/real.wa, whose layout.wa says what each op does. Only node has them.
// fs has no handles for names, so a handle for a file is its path, with its device & inode to tell whether it's still that file.
// What moves in here has its path changed. What another program moves is gone, till it's looked up again
import fs from "node:fs";
import { spawnSync } from "node:child_process";
import { text } from "./os.js";

const [DIR, REG, LNK, FIFO] = [0x4000, 0x8000, 0xa000, 0x1000];
// WASI's numbers for errors
const ERRNO = {
  E2BIG: 1,
  EACCES: 2,
  EAGAIN: 6,
  EBADF: 8,
  EBUSY: 10,
  EEXIST: 20,
  EFBIG: 22,
  EINTR: 27,
  EINVAL: 28,
  EIO: 29,
  EISDIR: 31,
  ELOOP: 32,
  EMFILE: 33,
  EMLINK: 34,
  ENAMETOOLONG: 37,
  ENFILE: 41,
  ENODEV: 43,
  ENOENT: 44,
  ENOMEM: 48,
  ENOSPC: 51,
  ENOSYS: 52,
  ENOTDIR: 54,
  ENOTEMPTY: 55,
  ENOTSUP: 58,
  ENXIO: 60,
  EOVERFLOW: 61,
  EPERM: 63,
  EPIPE: 64,
  EROFS: 69,
  ESPIPE: 70,
  ETXTBSY: 74,
  EXDEV: 75,
};
// a file's type as WASI has it, by the top 4 bits of its mode
const TYPE = { 1: 0, 2: 2, 4: 3, 6: 1, 8: 4, 10: 7 };
const BIG = { bigint: true };

const fail = (code) => {
  throw Object.assign(new Error(code), { code });
};
// paths are strings with a char for each byte
const raw = (s) => Buffer.from(s, "latin1");
const join = (dir, name) => (dir === "/" ? "/" + name : `${dir}/${name}`);
const same = (a, b) => a.dev === b.dev && a.ino === b.ino;

// Gives what a Kernel's host has as real: (u8, op, h, p, n, q, r, s, at), u8 being os's memory
export function real() {
  // By their number: { path, dev, ino, fds } for a name, path being null once it's removed, or { fd, of } for data, of being its name's
  const handles = [];
  const uid = process.getuid?.() ?? 0;
  const gid = process.getgid?.() ?? 0;
  // Programs in here run as root, so what belongs to whoever runs node is root's. What's really root's is nobody's then
  const id = (n, mine) => (n === mine ? 0 : n || 65534);

  const add = (x) => {
    let h = handles.indexOf(undefined);
    if (h < 0) h = handles.length;
    handles[h] = x;
    return h;
  };
  const names = () => handles.filter((x) => x?.fds);
  // a handle for what's at path
  const name = (path) => {
    const { dev, ino } = fs.lstatSync(raw(path), BIG);
    // others for this file may have a path that's gone
    for (const x of names()) if (x.dev === dev && x.ino === ino) x.path = path;
    return add({ path, dev, ino, fds: new Set() });
  };
  // x's stat, if it's still at its path
  const check = (x) => {
    if (x.path === null) fail("ENOENT");
    const st = fs.lstatSync(raw(x.path), BIG);
    if (!same(st, x)) fail("ENOENT");
    return st;
  };
  const pathOf = (x) => (check(x), raw(x.path));
  // one that's open can be reached with no name too
  const fdOf = (x) => x.fds.values().next().value;
  const stat = (x) => (x.fds.size ? fs.fstatSync(fdOf(x), BIG) : check(x));
  // the path of the name at p in dir h
  const inDir = (u8, h, p, n) => {
    const s = text(u8.subarray(p, p + n));
    if (!s) fail("ENOENT");
    if (s.includes("\0")) fail("EINVAL");
    check(handles[h]);
    return join(handles[h].path, s);
  };
  const size = (at) => {
    if (at < 0n) fail("EINVAL");
    if (at > Number.MAX_SAFE_INTEGER) fail("EFBIG");
    return Number(at);
  };
  const view = (u8, p, n) => new DataView(u8.buffer, u8.byteOffset + p, n);
  const words = (u8, p, a) =>
    a.forEach((x, i) => view(u8, p, a.length * 8).setBigInt64(i * 8, x, true));
  // puts b at p, & gives how much of it had room
  const put = (u8, p, n, b) => {
    b = b.subarray(0, n);
    u8.set(b, p);
    return b.length;
  };

  const mkfifo = (path, mode) => {
    if (fs.lstatSync(raw(path), { throwIfNoEntry: false })) fail("EEXIST");
    // node can't make one, & takes args only as UTF-8
    const s = raw(path).toString();
    if (Buffer.from(s).compare(raw(path))) fail("ENOTSUP");
    const { status, error } = spawnSync(
      "mkfifo",
      ["-m", (mode & 0o777).toString(8), s],
      { stdio: "ignore" },
    );
    if (error) fail("ENOTSUP");
    if (status) fail("EACCES");
  };

  // in the order of layout.wa
  const ops = [
    function root(u8, _h, p, n) {
      // os has done what umask is for
      process.umask(0);
      const path = text(
        fs.realpathSync(raw(text(u8.subarray(p, p + n))), {
          encoding: "buffer",
        }),
      );
      if (!fs.statSync(raw(path)).isDirectory()) fail("ENOTDIR");
      return name(path);
    },
    function look(u8, h, p, n) {
      const path = inDir(u8, h, p, n);
      if (!path.endsWith("/..")) return name(path);
      const up = handles[h].path;
      return name(up.slice(0, up.lastIndexOf("/")) || "/");
    },
    function drop(_u8, h) {
      const { fd, of } = handles[h];
      handles[h] = undefined;
      if (!of) return 0;
      of.fds.delete(fd);
      fs.closeSync(fd);
      return 0;
    },
    function stat_(u8, h, p) {
      const s = stat(handles[h]);
      words(u8, p, [
        s.dev,
        s.ino,
        0n,
        0n,
        s.size,
        s.atimeNs,
        s.mtimeNs,
        s.ctimeNs,
        s.blocks ?? 0n,
        s.rdev,
      ]);
      const v = view(u8, p, 32);
      v.setInt32(16, Number(s.mode), true);
      v.setInt32(20, Number(s.nlink), true);
      v.setInt32(24, id(Number(s.uid), uid), true);
      v.setInt32(28, id(Number(s.gid), gid), true);
      return 0;
    },
    (u8, h, p, n) =>
      put(
        u8,
        p,
        n,
        fs.readlinkSync(pathOf(handles[h]), { encoding: "buffer" }),
      ),
    (u8, h, p, n) => put(u8, p, n, pathOf(handles[h])),
    function list(u8, h, p, n, _q, _r, _s, at) {
      const x = handles[h];
      // it's kept till all was asked for, so what changes meanwhile doesn't matter
      if (!at) x.list = fs.readdirSync(pathOf(x), { encoding: "buffer" });
      let i = Number(at);
      let used = 0;
      for (; i < (x.list?.length ?? 0); i++) {
        const b = x.list[i];
        if (used + 24 + b.length > n) break;
        let st;
        try {
          st = fs.lstatSync(raw(join(x.path, text(b))), BIG);
        } catch (e) {
          // removed just now. Otherwise we may see names but not what they are
          if (e.code === "ENOENT") continue;
        }
        const v = view(u8, p + used, 24);
        v.setBigInt64(0, BigInt(i + 1), true);
        v.setBigInt64(8, st?.ino ?? 0n, true);
        v.setInt32(16, b.length, true);
        v.setInt32(20, TYPE[Number(st?.mode ?? 0n) >> 12] ?? 0, true);
        u8.set(b, p + used + 24);
        used += 24 + b.length;
      }
      if (!used) x.list = undefined;
      return used;
    },
    function open(_u8, h, _p, _n, q) {
      const x = handles[h];
      const c = fs.constants;
      const how = [c.O_RDONLY, c.O_RDONLY, c.O_WRONLY, c.O_RDWR][q & 3];
      // never as our terminal, waiting, or through a symlink that's there now
      const fd = fs.openSync(
        pathOf(x),
        how | c.O_NONBLOCK | c.O_NOCTTY | c.O_NOFOLLOW,
      );
      try {
        if (!same(fs.fstatSync(fd, BIG), x)) fail("ENOENT");
        // not before we know it's the right one
        if (q & 4) fs.ftruncateSync(fd, 0);
      } catch (e) {
        fs.closeSync(fd);
        throw e;
      }
      x.fds.add(fd);
      return add({ fd, of: x });
    },
    (u8, h, p, n, _q, _r, _s, at) =>
      fs.readSync(handles[h].fd, u8, p, n, size(at)),
    function write(u8, h, p, n, _q, _r, _s, at) {
      const { fd } = handles[h];
      // what another program adds between these two is lost, as node can't write at the end of a file that wasn't opened for that
      return fs.writeSync(
        fd,
        u8,
        p,
        n,
        at < 0n ? fs.fstatSync(fd).size : size(at),
      );
    },
    (_u8, h, _p, _n, _q, _r, _s, at) =>
      fs.ftruncateSync(handles[h].fd, size(at)),
    (_u8, h) => fs.fdatasyncSync(handles[h].fd),
    function make(u8, h, p, n, q, r, s) {
      const path = inDir(u8, h, p, n);
      const mode = q & 0xfff;
      switch (q & 0xf000) {
        case DIR:
          return fs.mkdirSync(raw(path), mode);
        case LNK: {
          const to = text(u8.subarray(r, r + s));
          if (to.includes("\0")) fail("EINVAL");
          return fs.symlinkSync(raw(to), raw(path));
        }
        case FIFO:
          return mkfifo(path, mode);
        case REG:
          // only if it isn't there
          return fs.closeSync(fs.openSync(raw(path), "wx", mode));
      }
      fail("EPERM");
    },
    function remove(u8, h, p, n, q) {
      const path = inDir(u8, h, p, n);
      if (q) fs.rmdirSync(raw(path));
      else fs.unlinkSync(raw(path));
      for (const x of names()) if (x.path === path) x.path = null;
    },
    function move(u8, h, p, n, q, r, s) {
      const from = inDir(u8, h, p, n);
      const to = inDir(u8, q, r, s);
      fs.renameSync(raw(from), raw(to));
      if (from === to) return;
      for (const x of names()) {
        if (x.path === to) x.path = null;
        else if (x.path === from || x.path?.startsWith(from + "/"))
          x.path = to + x.path.slice(from.length);
      }
    },
    (u8, h, p, n, q) =>
      fs.linkSync(pathOf(handles[q]), raw(inDir(u8, h, p, n))),
    function mode(_u8, h, _p, _n, q) {
      const x = handles[h];
      if (x.fds.size) return fs.fchmodSync(fdOf(x), q);
      // it would change what the symlink leads to, which may be outside the dir we were given
      if ((Number(check(x).mode) & 0xf000) === LNK) fail("ENOTSUP");
      return fs.chmodSync(raw(x.path), q);
    },
    function owner(_u8, h, _p, _n, q, r) {
      const x = handles[h];
      const [u, g] = [q || uid, r || gid].map((i) => Math.max(i, -1));
      return x.fds.size
        ? fs.fchownSync(fdOf(x), u, g)
        : fs.lchownSync(pathOf(x), u, g);
    },
    function times(u8, h, p, _n, q) {
      const x = handles[h];
      const v = view(u8, p, 16);
      const time = (at, how) => {
        if (how & 2) return Date.now() / 1000;
        // node has the OS keep a time that isn't a number, but only takes that, & those before 1970, as a Date
        if (!how) return new Date(NaN);
        const ns = v.getBigInt64(at, true);
        return ns < 0n ? new Date(Number(ns / 1000000n)) : Number(ns) / 1e9;
      };
      const [a, m] = [time(0, q & 3), time(8, (q >> 2) & 3)];
      return x.fds.size
        ? fs.futimesSync(fdOf(x), a, m)
        : fs.lutimesSync(pathOf(x), a, m);
    },
    function free(u8, h, p) {
      const s = fs.statfsSync(pathOf(handles[h]), BIG);
      words(u8, p, [s.bsize, s.blocks, s.bfree, s.bavail, s.files, s.ffree]);
    },
  ];
  return (u8, op, ...a) => {
    try {
      return ops[op - 1](u8, ...a) ?? 0;
    } catch (e) {
      return -(ERRNO[e.code] ?? ERRNO.EIO);
    }
  };
}
