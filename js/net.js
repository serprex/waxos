// Node's sockets, for layers/os/net.wa, whose layout.wa says what each op does. Node tells how things went later, but os asks & wants to know at once.
// So what came is kept here till it's asked for, & heard is called when there's something new. It isn't called while os does something
import net_ from "node:net";
import dgram from "node:dgram";
import dns from "node:dns";
import fs from "node:fs";
import { networkInterfaces } from "node:os";
import { ERRNO, bytes } from "./os.js";

const [INET, INET6, STREAM] = [2, 10, 1];
const [REUSE, BROADCAST, ALIVE, LINGER, NODELAY, V6ONLY] = [
  0x10002, 0x10006, 0x10009, 0x1000d, 0x60001, 0x29001a,
];
// with this much that wasn't read yet a stream waits, & datagrams are lost
const ROOM = 1 << 16;
const DGROOM = 1 << 17;
// how many ms what was sent has to get out when the first process has ended
const LAST = 5000;
const SYSTEMD = "/run/systemd/resolve/resolv.conf";

// an IPv6 address as 8 numbers, & as text
const groups = (s) => {
  s = s.replace(
    /(\d+)\.(\d+)\.(\d+)\.(\d+)$/,
    (_, a, b, c, d) =>
      ((a << 8) | b).toString(16) + ":" + ((c << 8) | d).toString(16),
  );
  const [a, b] = s.split("::").map((x) => (x ? x.split(":") : []));
  const all = b ? [...a, ...Array(8 - a.length - b.length).fill("0"), ...b] : a;
  return all.map((x) => parseInt(x, 16));
};
const links = () =>
  Object.entries(networkInterfaces()).flatMap(([name, all]) =>
    all.map((x) => [name, x.scopeid]),
  );
// { address, port } of the sockaddr at p
const from = (u8, p) => {
  const v = new DataView(u8.buffer, u8.byteOffset + p);
  const port = v.getUint16(2);
  if (v.getUint16(0, true) === INET)
    return { address: u8.subarray(p + 4, p + 8).join("."), port };
  const g = Array.from({ length: 8 }, (_, i) => v.getUint16(8 + 2 * i));
  const scope = v.getUint32(24, true);
  const name = scope && links().find((x) => x[1] === scope)?.[0];
  const address = g.map((x) => x.toString(16)).join(":");
  return { address: name ? `${address}%${name}` : address, port };
};
// puts such a name at p, for a socket of that family
const name = (u8, p, family, { address, port }) => {
  const v = new DataView(u8.buffer, u8.byteOffset + p);
  u8.fill(0, p, p + 132);
  v.setUint32(0, family === INET ? 16 : 28, true);
  v.setUint16(4, family, true);
  v.setUint16(6, port);
  if (family === INET) return u8.set(address.split("."), p + 8);
  const [ip, link] = address.split("%");
  groups(ip.includes(":") ? ip : "::ffff:" + ip).forEach((x, i) =>
    v.setUint16(12 + 2 * i, x),
  );
  if (link) v.setUint32(28, links().find((x) => x[0] === link)?.[1] ?? 0, true);
};

// Gives { call, some, flush }: a host's net, whether there's a handle to be told, & a promise for when all is sent
export function net(heard) {
  // by handle: { h, family, type, opts, err }, & for streams { server, queue } or { s, got, size, open, end },
  // for datagrams { d, got, size, ask }
  const all = [];
  const changed = new Set();
  // writes that aren't done
  let busy = 0;
  let idle = () => {};

  const told = (x) => {
    if (all[x.h] !== x) return;
    if (!changed.size) queueMicrotask(heard);
    changed.add(x.h);
  };
  const add = (x) => {
    let h = all.indexOf(undefined);
    if (h < 0) h = all.length;
    all[h] = Object.assign(x, { h, err: 0, got: [], size: 0 });
    return h;
  };
  const errno = (e) => ERRNO[e.code] ?? ERRNO.EIO;
  const failed = (x) => (e) => {
    x.err = errno(e);
    told(x);
  };
  const sent = (x) => {
    busy++;
    return (e) => {
      if (e && x.type !== STREAM) failed(x)(e);
      if (!--busy) idle();
    };
  };
  const option = (x, opt) => {
    const v = x.opts.get(opt);
    if (v === undefined) return;
    if (opt === NODELAY) x.s?.setNoDelay(!!v);
    if (opt === ALIVE) x.s?.setKeepAlive(!!v);
    if (opt === BROADCAST && x.bound) x.d.setBroadcast(!!v);
  };
  const options = (x) => {
    for (const opt of x.opts.keys()) option(x, opt);
  };

  const stream = (x, s) => {
    x.s = s;
    s.on("data", (b) => {
      x.got.push(b);
      x.size += b.length;
      if (x.size >= ROOM) s.pause();
      told(x);
    });
    s.on("end", () => {
      x.end = true;
      told(x);
    });
    s.on("drain", () => told(x));
    s.on("error", failed(x));
    s.on("close", () => {
      x.end = x.closed = true;
      told(x);
    });
  };
  // Does what start does, which calls its arg once it's done. The first time it gives EAGAIN, & after that how it went.
  // If something else is asked meanwhile, that has to wait
  const later = (x, what, start) => {
    if (!x.ask) {
      const done = (e) => {
        if (ask.r !== undefined) return;
        ask.r = e ? -errno(e) : 0;
        told(x);
      };
      const ask = (x.ask = { what, done });
      try {
        start(done);
      } catch (e) {
        done(e);
      }
    }
    const { r } = x.ask;
    if (r === undefined) return -ERRNO.EAGAIN;
    const same = x.ask.what === what;
    x.ask = undefined;
    return same ? r : later(x, what, start);
  };
  // the first n bytes that came
  const take = (x, u8, p, n, keep) => {
    let k = 0;
    let i = 0;
    while (k < n && i < x.got.length) {
      const b = x.got[i].subarray(0, n - k);
      u8.set(b, p + k);
      k += b.length;
      if (b.length < x.got[i].length) {
        if (!keep) x.got[i] = x.got[i].subarray(b.length);
        break;
      }
      i++;
    }
    if (keep) return k;
    x.got.splice(0, i);
    x.size -= k;
    if (x.size < ROOM) x.s.resume();
    return k;
  };
  // an error is told once
  const error = (x) => {
    const e = x.err;
    x.err = 0;
    return e;
  };
  const shutServer = (x) => {
    x.server?.close();
    for (const s of x.queue ?? []) s.destroy();
    x.server = undefined;
  };

  // in the order of layout.wa
  const ops = [
    (_u8, _h, _p, family, type) => add({ family, type, opts: new Map() }),
    function close(_u8, h) {
      const x = all[h];
      all[h] = undefined;
      changed.delete(h);
      shutServer(x);
      if (x.s) {
        x.s.resume();
        if (x.opts.get(LINGER) === 0 && !x.s.connecting) x.s.resetAndDestroy();
        else if (x.s.connecting) x.s.destroy();
        else x.s.destroySoon();
      }
      // it would forget what it hasn't sent yet
      if (x.sending) x.shut = () => x.d.close();
      else x.d?.close();
    },
    function set(_u8, h, _p, opt, v, w) {
      const x = all[h];
      if (opt === LINGER) x.opts.set(opt, v ? w : undefined);
      else {
        x.opts.set(opt, v);
        option(x, opt);
      }
    },
    function bind(u8, h, p) {
      const x = all[h];
      const at = from(u8, p);
      const ipv6Only = !!x.opts.get(V6ONLY);
      return later(x, "bind", (done) => {
        x.at = at.address;
        if (x.type === STREAM) {
          x.queue = [];
          x.server = net_.createServer({
            allowHalfOpen: true,
            pauseOnConnect: true,
          });
          x.server.on("error", done);
          x.server.on("connection", (s) => {
            s.on("error", () => {});
            x.queue.push(s);
            told(x);
          });
          x.server.listen(
            { host: at.address, port: at.port, ipv6Only, exclusive: true },
            () => done(),
          );
          return;
        }
        x.d = dgram.createSocket({
          type: x.family === INET ? "udp4" : "udp6",
          ipv6Only,
          reuseAddr: !!x.opts.get(REUSE),
        });
        x.d.on("error", (e) => (x.ask ? x.ask.done(e) : failed(x)(e)));
        x.d.on("message", (b, who) => {
          if (x.size >= DGROOM) return;
          x.got.push({ b, who });
          x.size += b.length + 140;
          told(x);
        });
        x.d.bind({ address: at.address, port: at.port, exclusive: true }, () => {
          x.bound = true;
          options(x);
          done();
        });
      });
    },
    function connect(u8, h, p, n) {
      const x = all[h];
      if (x.type !== STREAM) {
        if (!n) {
          if (x.joined) x.d.disconnect();
          x.joined = false;
          return 0;
        }
        const to = from(u8, p);
        return later(x, `${to.address} ${to.port}`, (done) => {
          if (x.joined) x.d.disconnect();
          x.joined = false;
          x.d.connect(to.port, to.address, (e) => {
            x.joined = !e;
            done(e);
          });
        });
      }
      const to = from(u8, p);
      // one that was bound listens already, so that its port was known
      const localPort = x.server?.address()?.port;
      shutServer(x);
      stream(x, new net_.Socket({ allowHalfOpen: true }));
      x.s.on("connect", () => {
        x.open = true;
        options(x);
        told(x);
      });
      x.s.connect({
        host: to.address,
        port: to.port,
        localPort,
        // not for 0.0.0.0 & ::
        localAddress: /[1-9a-f]/.test(x.at) ? x.at : undefined,
      });
      return -ERRNO.EINPROGRESS;
    },
    // it does since bind. Those who came before this are in the queue
    () => 0,
    function accept(u8, h, p) {
      const x = all[h];
      for (let s; (s = x.queue?.shift()); ) {
        if (s.remoteAddress === undefined) continue;
        const { family, type, opts } = x;
        name(u8, p, family, { address: s.remoteAddress, port: s.remotePort });
        const y = { family, type, opts: new Map(opts), open: true };
        const k = add(y);
        stream(y, s);
        options(y);
        s.resume();
        return k;
      }
      return -ERRNO.EAGAIN;
    },
    function name_(u8, h, p, _n, its) {
      const x = all[h];
      let at;
      if (x.d) at = its ? x.d.remoteAddress() : x.d.address();
      else if (x.server) at = x.server.address();
      else if (its)
        at = { address: x.s.remoteAddress, port: x.s.remotePort };
      else at = { address: x.s.localAddress, port: x.s.localPort };
      if (at?.address === undefined) return -ERRNO.ENOTCONN;
      name(u8, p, x.family, at);
    },
    function send(u8, h, p, n, q) {
      const x = all[h];
      if (x.err) return -error(x);
      if (x.type === STREAM) {
        if (x.closed || x.s.destroyed) return -ERRNO.EPIPE;
        if (x.s.writableNeedDrain) return -ERRNO.EAGAIN;
        n = Math.min(n, ROOM);
        x.s.write(u8.slice(p, p + n), sent(x));
        return n;
      }
      if (q && x.joined) return -ERRNO.EISCONN;
      const b = u8.slice(p, p + n);
      const done = sent(x);
      const over = (e) => {
        done(e);
        if (!--x.sending) x.shut?.();
      };
      x.sending = (x.sending ?? 0) + 1;
      if (!q) x.d.send(b, over);
      else {
        const to = from(u8, q);
        x.d.send(b, to.port, to.address, over);
      }
      return n;
    },
    function recv(u8, h, p, n, keep, r) {
      const x = all[h];
      if (x.type === STREAM) {
        if (x.size) return take(x, u8, p, n, keep);
        if (x.err) return -error(x);
        return x.end ? 0 : -ERRNO.EAGAIN;
      }
      if (x.err) return -error(x);
      if (!x.got.length) return -ERRNO.EAGAIN;
      const { b, who } = x.got[0];
      if (!keep) {
        x.got.shift();
        x.size -= b.length + 140;
      }
      if (r) name(u8, r, x.family, who);
      u8.set(b.subarray(0, n), p);
      return Math.min(n, b.length);
    },
    function shut(_u8, h) {
      all[h].s.end();
    },
    function ready(u8, h, p) {
      const x = all[h];
      const err = x.err ? 8 : 0;
      let n = x.size;
      let bits;
      if (x.d) {
        n = x.got[0]?.b.length ?? 0;
        bits = (x.got.length && 1) | 2;
      } else if (!x.s) bits = x.queue?.length && 1;
      else if (!x.open && !x.closed) bits = 0;
      else {
        const { s } = x;
        bits =
          (x.size || x.end ? 1 : 0) |
          (x.closed || !s.writableNeedDrain ? 2 : 0) |
          (x.closed || (x.end && s.writableFinished) ? 4 : 0);
      }
      new DataView(u8.buffer, u8.byteOffset + p).setUint32(0, n, true);
      return bits | err;
    },
    (_u8, h) => -error(all[h]),
    function next() {
      for (const h of changed) {
        changed.delete(h);
        return h;
      }
      return -ERRNO.EAGAIN;
    },
    function names(u8, _h, p, n) {
      let servers = dns.getServers();
      // nothing in here can reach systemd's own server. This file has those it asks
      if (servers.includes("127.0.0.53"))
        servers = Array.from(
          fs.readFileSync(SYSTEMD, "latin1").matchAll(/^nameserver\s+(\S+)/gm),
          (m) => m[1],
        );
      let used = 0;
      for (const s of servers) {
        const b = bytes(s + "\n");
        // only whole ones
        if (used + b.length > n) break;
        u8.set(b, p + used);
        used += b.length;
      }
      return used;
    },
  ];
  return {
    call(u8, op, ...a) {
      try {
        return ops[op - 1](u8, ...a) ?? 0;
      } catch (e) {
        return -errno(e);
      }
    },
    some: () => changed.size > 0,
    flush: () =>
      busy
        ? new Promise((go) => {
            idle = go;
            setTimeout(go, LAST);
          })
        : Promise.resolve(),
  };
}
