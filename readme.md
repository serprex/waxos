It boots by PVH, fills a file system in memory from the initrd, & runs `/waxhost` in ring 0.
waxhost is a static Linux program with wasmtime; the kernel answers its syscalls, so the same binary runs on Linux & in waxos.

POSIX layer's tools are WASI programs, written in [wawk](wawk) (awk) or wat or wawk's wasm macro assembler.

```
./run.sh                          the posix layer, & its sh
./run.sh -l LAYER                 pick a layer
./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off
./run.sh -n                       only build; the root is in target/waxos/LAYER/root
./run.sh -w                       build the web page, in target/web/LAYER/site
STRACE=1 ./run.sh ...             log each syscall waxhost makes
QEMUFLAGS='-s -S' ./run.sh ...    more flags for QEMU
```

## Layers

What you get at the prompt comes from a layer picked at build time: a dir in `layers/` with a `layer.conf` (`needs`, `init`, `ext`).
Each layer's `root/` goes in as is, `user/*.wa` are built with wawk's assembler to `/bin`, `user/*.wat` with wasm-tools, scripts with `#!` go as they are, & source lands in `/src/<layer>` so waxos can rebuild the tools.

- base: shared include (`wasi.wa`), `/tmp`, `/etc/waxos/`
- wawk, luwa: the runtimes in `/lib`, & the shims that run them as `wawk`/`awk` & `luwa`/`lua`
- wash: the shell, `/bin/wash` & `/bin/sh`
- posix: needs base wash wawk. POSIX.1-2024 minus the optional groups

## In a browser

`web/` runs the same programs in a page, without the kernel or waxhost: `kernel.js` has the files, pipes & processes, & `proc.js` gives a program the imports `host/src/wasi.rs` does.
Each command is a worker. Files are gone when the page is reloaded. `.github/workflows/web.yml` tests it & puts it on GitHub Pages.

```
./run.sh -w && python3 -m http.server -d target/web/posix/site
node web/node.js target/web/posix/site/root.tar.gz sh /test/run.sh     the tests, in node
```

Building needs awk & [wasm-tools](https://github.com/bytecodealliance/wasm-tools).

## Layout

- `kernel/` kernel, `x86_64-unknown-none`, built by `run.sh`
- `host/` waxhost: wasmtime, WASI shims, & syscall server
- `wawk/`, `luwa/` submodules
- `layers/` layers
- `web/` the page, & a runner for node
- `run.sh` build & boot in QEMU