It boots by PVH, fills a file system in memory from the initrd, & runs `/waxhost` in ring 0.
waxhost is a static Linux program with wasmtime; the kernel answers its syscalls, so the same binary runs on Linux & in waxos.

POSIX layer's tools are WASI programs, written in [wawk](wawk) (awk) or wat or wawk's wasm macro assembler.

```
./run.sh                          the posix layer, & its sh
./run.sh -l LAYER                 pick a layer
./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off
./run.sh -n                       only build; the root is in target/waxos/LAYER/root
./run.sh -w                       build the web page, in target/web/LAYER/site
./run.sh -w -l posix -l lua       a web page with a menu of layers; the first is the default
./run.sh -b                       build with only waxhost & the source, see below
STRACE=1 ./run.sh ...             log each syscall waxhost makes
QEMUFLAGS='-s -S' ./run.sh ...    more flags for QEMU
```

## Layers

What you get at the prompt comes from a layer picked at build time: a dir in `layers/` with a `layer.conf` (`needs`, `build`, `init`, `ext`).
Layers named by `build` have the tools it's built with. They get a root of their own & stay out of the image.
Each layer's `root/` goes in as is, `user/*.wa` are built with wawk's assembler to `/bin`, `user/*.wat` with wasm-tools, scripts with `#!` go as they are, & source lands in `/src/<layer>` so waxos can rebuild the tools.

- base: shared include (`wasi.wa`), `/tmp`, `/etc/waxos/`
- wawk: the runtime in `/lib`, & the shim that runs it as `wawk` & `awk`
- wash: the shell, `/bin/wash` & `/bin/sh`
- posix: needs base wash wawk. POSIX.1-2024 minus the optional groups
- posix-c-dev: needs posix. `c17`, a C compiler & linker that builds itself, `yacc`, `lex`, `ar` & a C library
- lua: needs base wash, built with posix-c-dev. Lua 5.5 from [its C source](https://github.com/lua/lua). The `lua/` submodule is [a SHA-256 copy](https://github.com/serprex/lua256), as git won't put a SHA-1 submodule in a SHA-256 repo.
  `layers/lua/test/run.sh` runs Lua's own tests
- luwa: needs base, built with lua. Lua with a JIT: the runtime in `/lib`, & the shim that runs it as `luwa` & `lua`.
  `layers/luwa/test/run.sh` checks that luwa builds itself to the same bytes

## From nothing

Building uses the host's awk & wasm-tools. With `-b` it needs neither: `layers/base/boot` gets to wawk from a 211 byte wasm file & source.
Each step is built by the one before:

- `hex0.wasm` turns hex into bytes, & is built from `hex0.hex` by itself
- `hex1.hex` adds names & lengths
- `wat.h1` reads a small part of wat
- `wa0.wat` reads the part of `.wa` that wawk is written in. That wawk runs `make.awk`, which builds wawk again & all the rest
- `layers/posix-c-dev/c17/cc0.awk` compiles a part of C to that small part of wat. It builds c17, which builds itself again. This is how c17 is always built, so no C compiler is needed

`sh layers/base/boot/check.sh target/x86_64-unknown-linux-musl/release/waxhost target/boot` compares the result with awk's & wasm-tools'.
`.wat` files in layers have to stick to what `wat.h1` reads.

## In a browser

`web/` runs the same programs in a page, without the kernel or waxhost: `kernel.js` has the files, pipes & processes, & `proc.js` gives a program the imports `host/src/wasi.rs` does.
Each command is a worker. Files are gone when the page is reloaded.
With more than one `-l`, the page has a menu to pick a layer, & `?layer=lua` in its URL does too. `.github/workflows/web.yml` tests it & puts it on GitHub Pages.

```
./run.sh -w && python3 -m http.server -d target/web/posix/site
node web/node.js target/web/posix/site/posix.tar.gz sh /test/run.sh     the tests, in node
```

Building needs awk & [wasm-tools](https://github.com/bytecodealliance/wasm-tools).

## Layout

- `kernel/` kernel, `x86_64-unknown-none`, built by `run.sh`
- `host/` waxhost: wasmtime, WASI shims, & syscall server
- `wawk/`, `luwa/`, `lua/` submodules
- `layers/` layers
- `web/` the page, & a runner for node
- `run.sh` build & boot in QEMU