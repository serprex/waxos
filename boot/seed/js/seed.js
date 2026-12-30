// The seed where the engine is one for JS. It does what the seed & k0 do on a CPU, but the engine runs wasm by itself, so there's no k0 on the tape:
// each program reads the next text & writes the next program. The last is k1, see kernel/wasm/, which this has make modules & sleep.
// It has nothing that's only in node or a page. host is what differs:
//   write(fd, bytes)     for 1 & 2
//   read(n)              what was typed, n bytes at most, null if there won't be more. When tty() is 2, a number is a signal, or 0 for an empty line
//   wait(ms)             a promise, for then or when there's something to read
//   tty()                has a terminal give keys as they come. 0 if there's none, 2 if it does lines, echo & signals by itself, as the page
//   modes(modes, chars)  what programs set for one that's 2: [lines, echo, signals], & its characters, see tty_chars in layers/os/tty.wa
//   size()               its [rows, columns]
//   quit(status)         k1 ended
//   memory               how many MiB k1 has, 2048 at most, 1024 if not given
//   real(u8, op, ..)     the computer's own files, see js/real.js. If it has them
//   screen(u8, op, ..)   its screen, & sound(u8, op, ..) its sound: see SC_ & SN_ in layers/os/layout.wa, but SC_PUT is
//                        (frame, x, y, w, h) for part of the whole frame, & SN_PUT (s, at, n, 0) asks how much it can take, & 1 gives it that
//   device()             what happened to those: 4 numbers, see DV_ in layers/os/layout.wa, or nothing. wait has to end when there's something
//   file(u8, op, h, p, n)    files for them when it has neither, see DF_ in kernel/dev.wa
//   net(u8, op, ..)      its network, see js/net.js. Also only if it has that. wait has to end when something happens there

const GUESTFD = 3;
const [EBADF, ENOENT, ENOSYS, EROFS] = [8, 44, 52, 69];
const latin = (b) => Array.from(b, (c) => String.fromCharCode(c)).join("");

class Exit extends Error {}

// The first text is h0
function unhex(text) {
  const d = text.filter((c) => c >= 48 && c < 64);
  return Uint8Array.from(
    { length: d.length >> 1 },
    (_, i) => ((d[2 * i] - 48) << 4) | (d[2 * i + 1] - 48),
  );
}

// The files of a tar, by name
function files(tar) {
  const all = new Map();
  for (let h = 0; h + 512 <= tar.length && tar[h]; ) {
    const field = (at, n) =>
      latin(tar.subarray(h + at, h + at + n)).replace(/\0.*/s, "");
    const size = parseInt(field(124, 12), 8) || 0;
    const dir = field(345, 155);
    all.set(
      ((dir && dir + "/") + field(0, 100)).replace(/^\.\//, ""),
      tar.subarray(h + 512, h + 512 + size),
    );
    h += 512 + Math.ceil(size / 512) * 512;
  }
  return all;
}

export async function seed(tape, host) {
  // the tar has its magic at 257, & starts right after a text
  let tarat = 0;
  while (
    tarat < tape.length &&
    latin(tape.subarray(tarat + 257, tarat + 262)) !== "ustar"
  ) {
    const end = tape.indexOf(0, tarat);
    tarat = end < 0 ? tape.length : end + 1;
  }
  const tar = tape.subarray(tarat);
  const texts = tape.subarray(0, tarat);
  let at = 0;
  const next = () => {
    const end = texts.indexOf(0, at);
    const t = texts.subarray(at, end < 0 ? texts.length : end);
    at = end < 0 ? texts.length : end + 1;
    return t;
  };
  let wasm = unhex(next());
  let maker = wasm;
  while (at < texts.length) {
    const made = await program(wasm, next(), tar, host, maker);
    maker = wasm;
    wasm = made;
  }
}

// Runs one with its text. maker is the program that wrote it. Gives what it wrote
async function program(wasm, text, tar, host, maker) {
  let x;
  const u8 = () => new Uint8Array(x.memory.buffer);
  const view = () => new DataView(x.memory.buffer);
  const put = (p, v) => view().setUint32(p, v, true);
  const args = [
    "k0",
    ...latin(text)
      .split(/[\0- ]+/)
      .filter(Boolean),
  ].map((a) => Uint8Array.from(a + "\0", (c) => c.charCodeAt(0)));
  const out = [];
  const open = [{ data: text, at: 0 }];
  let all;
  const wasi_snapshot_preview1 = {
    args_sizes_get(n, size) {
      put(n, args.length);
      put(
        size,
        args.reduce((s, a) => s + a.length, 0),
      );
      return 0;
    },
    args_get(list, to) {
      for (const a of args) {
        put(list, to);
        u8().set(a, to);
        list += 4;
        to += a.length;
      }
      return 0;
    },
    fd_read(fd, iov, n, res) {
      const f = open[fd];
      if (!f) return EBADF;
      const v = view();
      let sum = 0;
      for (; n > 0; n--, iov += 8) {
        const b = f.data.subarray(f.at, f.at + v.getUint32(iov + 4, true));
        u8().set(b, v.getUint32(iov, true));
        f.at += b.length;
        sum += b.length;
      }
      put(res, sum);
      return 0;
    },
    fd_write(fd, iov, n, res) {
      if (fd !== 1 && fd !== 2) return EBADF;
      const v = view();
      let sum = 0;
      for (; n > 0; n--, iov += 8) {
        const b = u8().slice(
          v.getUint32(iov, true),
          v.getUint32(iov, true) + v.getUint32(iov + 4, true),
        );
        if (fd === 1) out.push(b);
        else host.write(2, b);
        sum += b.length;
      }
      put(res, sum);
      return 0;
    },
    fd_close: (fd) => (delete open[fd], 0),
    fd_prestat_get(fd, res) {
      if (fd !== GUESTFD) return EBADF;
      put(res, 0);
      put(res + 4, 1);
      return 0;
    },
    // only to read
    path_open(_dir, _flags, p, n, oflags, _rights, _inherit, _fdflags, res) {
      if (oflags) return EROFS;
      all ??= files(tar);
      const data = all.get(latin(u8().subarray(p, p + n)));
      if (!data) return ENOENT;
      let fd = GUESTFD + 1;
      while (open[fd]) fd++;
      open[fd] = { data, at: 0 };
      put(res, fd);
      return 0;
    },
    proc_exit(status) {
      throw Object.assign(new Exit(`it ended with ${status}`), { status });
    },
  };

  // k1's compiler, once it gave us that. It has its own memory, which can't get smaller, so one that got large isn't used again
  let compiler;
  let comp;
  const COMPKEEP = 64 * 1048576;
  // where what's kept of compiled code goes, & how much room there is
  let into = 0;
  let room = 0;
  // A piece of code from a memory: the n bytes at p are a module, whose funcs go in k1's table before end, & np bytes at kept stay with k1
  const piece = (memory, p, n, kept, np, end) => {
    if (np > room) {
      // nor does what comes after it. k1 sees how much it was
      room = -1;
      return 1;
    }
    u8().set(new Uint8Array(memory.buffer, kept, np), into);
    into += np;
    room -= np;
    if (!x.codes(end)) return 0;
    try {
      new WebAssembly.Instance(
        new WebAssembly.Module(new Uint8Array(memory.buffer, p, n)),
        { rt: { memory: x.memory, code: x.code } },
      );
      return 1;
    } catch (e) {
      host.write(2, new TextEncoder().encode(`seed: ${e.message}\n`));
      return 0;
    }
  };

  const k0 = {
    fd_read: wasi_snapshot_preview1.fd_read,
    // at the end of memory, which gets as long as it is to be first. k1 uses all that's before it
    tar(len) {
      const end = Math.min(host.memory ?? 1024, 2048) * 1048576;
      x.memory.grow((end - x.memory.buffer.byteLength) / 65536);
      const p = (end - tar.length) & -4096;
      u8().set(tar, p);
      put(len, tar.length);
      return p;
    },
    // puts the program that wrote this one at p, if that's not 0. Gives its length
    maker(p) {
      if (p) u8().set(maker, p);
      return maker.length;
    },
    // see kernel/wasm/compiler.wa for these
    into(p, n) {
      into = p;
      room = n;
    },
    piece: (...a) => piece(x.memory, ...a),
    compiler(p, n) {
      try {
        compiler = new WebAssembly.Module(
          new Uint8Array(x.memory.buffer, p, n),
        );
        return 1;
      } catch (e) {
        host.write(2, new TextEncoder().encode(`seed: ${e.message}\n`));
        return 0;
      }
    },
    compile(p, n, at, checks, few) {
      comp ??= new WebAssembly.Instance(compiler, {
        jit: { piece: (...a) => piece(comp.memory, ...a) },
      }).exports;
      const to = comp.space(n);
      if (!to) return -comp.which();
      new Uint8Array(comp.memory.buffer).set(u8().subarray(p, p + n), to);
      return comp.make(to, n, at, checks, few) || -comp.which();
    },
    out(to, from, n) {
      u8().set(new Uint8Array(comp.memory.buffer, from, n), to);
    },
    compiled() {
      if (comp?.memory.buffer.byteLength > COMPKEEP) comp = undefined;
    },
    clock: () => performance.now(),
    wall: () => performance.timeOrigin + performance.now(),
    random(p, n) {
      // 64K is the most it gives at once
      for (let k = 0; k < n; k += 65536)
        crypto.getRandomValues(
          u8().subarray(p + k, p + Math.min(n, k + 65536)),
        );
    },
    wait: new WebAssembly.Suspending((ms) => host.wait(ms)),
    write: (fd, p, n) => host.write(fd, u8().slice(p, p + n)),
    read(p, n) {
      const b = host.read(n);
      if (b === null) return -1;
      if (typeof b === "number") return -2 - b;
      u8().set(b, p);
      return b.length;
    },
    tty: () => Number(host.tty()),
    modes: (p, c) =>
      host.modes(
        [...new Uint32Array(x.memory.buffer, p, 3)],
        u8().slice(c, c + 12),
      ),
    size() {
      const [rows, columns] = host.size();
      return (rows << 16) | columns;
    },
    real: (...a) => host.real?.(u8(), ...a) ?? -ENOSYS,
    net: (...a) => host.net?.(u8(), ...a) ?? -ENOSYS,
    screen: (...a) => host.screen?.(u8(), ...a) ?? -ENOSYS,
    sound: (...a) => host.sound?.(u8(), ...a) ?? -ENOSYS,
    device(to) {
      const e = host.device?.();
      e?.forEach((v, i) => put(to + 4 * i, v));
      return +!!e;
    },
    file: (...a) => host.file?.(u8(), ...a) ?? -ENOSYS,
    quit(status) {
      host.quit(status);
      throw new Exit("it quit");
    },
  };
  x = new WebAssembly.Instance(new WebAssembly.Module(wasm), {
    wasi_snapshot_preview1,
    k0,
  }).exports;
  try {
    await WebAssembly.promising(x._start)();
  } catch (e) {
    if (!(e instanceof Exit) || e.status) throw e;
  }
  const all_ = new Uint8Array(out.reduce((s, b) => s + b.length, 0));
  let n = 0;
  for (const b of out) {
    all_.set(b, n);
    n += b.length;
  }
  return all_;
}
