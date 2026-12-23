It boots by PVH, fills a file system in memory from the initrd, & runs `/waxhost` in ring 0.
waxhost is a static Linux program with our own wasm interpreter; the kernel answers its syscalls, so the same binary runs on Linux & in waxos.

POSIX layer's tools are WASI programs, written in [wawk](layers/wawk) (awk) or [`.wa`](boot/readme.md), a macro assembly language for wasm.

```
./run.sh                          the posix layer, & its sh
./run.sh -l LAYER                 pick a layer
./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off
./run.sh -n                       only build; the root is in target/waxos/LAYER/root
./run.sh -w                       build the web page, in target/web/LAYER/site
./run.sh -w -l posix -l lua       a web page with a menu of layers; the first is the default
STRACE=1 ./run.sh ...             log each syscall waxhost makes
CPUS=1 ./run.sh ...               how many cores, all of this computer's if not set
QEMUFLAGS='-s -S' ./run.sh ...    more flags for QEMU
```

`^C` goes to waxos. `^A x` stops QEMU.

## Layers

What you get at the prompt comes from a layer picked at build time: a dir in `layers/` with a `layer.sh`, which `build.sh` reads & describes.
Layers in `needs` go in the image too. Layers in `tools` are what it's built with: they get a root of their own & stay out of the image.
Each layer's `root/` goes in as is, `user/*.wa` are built with `wa` to `/bin`, scripts with `#!` go as they are, & source lands in `/src/<layer>` so waxos can rebuild the tools.

- base: shared includes (`wasi.wa`, regexes in `re.wa`, ..), `/tmp`, `/etc/waxos/`
- wawk: needs base. [awk](layers/wawk/readme.md), as `wawk` & `awk`, & `wa`, the assembler for `.wa`
- wash: the shell, `/bin/wash` & `/bin/sh`
- posix: needs base wash wawk. POSIX.1-2024 minus the optional groups. Regexes are in a plugin, `/lib/re.wasm`, which `grep`, `sed` & others load when they need one
- posix-upe: needs posix. `vi` & `ex`, `mailx`, `crontab`, `man`, `more` & `talk`. A plugin for sh, `/lib/sh/upe.wasm`, has `fc`, `jobs`, `fg` & `bg`, history, `set -o vi` & word of new mail.
  A file in `/lib/sh` is a builtin sh finds in the plugin it names. `sh layers/posix-upe/test/term` tests what needs a terminal
- posix-sw-dev: needs posix. `ar`, `make`, `nm` & `strip`, POSIX's Software Development option
- posix-c-dev: needs posix-sw-dev. `c17`, a C compiler & linker that builds itself, `yacc`, `lex`, `ctags` & a C library
- posix-xsi: needs posix-upe posix-c-dev. What XSI adds: `cal`, `compress`, `fuser`, `ipcs` & `ipcrm`, `link` & `unlink`, `nl`, its C functions, & an `echo` that knows `\n` & replaces posix's
- posix-xsi-dev: needs posix-xsi. SCCS (`admin`, `get`, `delta`, `sccs` & the rest), `cflow` & `cxref`
- self: needs posix. What `build.sh` needs to build the layers inside waxos: this repo's source in `/src/waxos`, less the Rust, & a `waxhost` script that runs the tools it's told to.
  `layers/self/test/run.sh` checks that waxos builds luwa, & all it's built with, to the same bytes as Linux
- lua: needs base wash, built with posix-c-dev. Lua 5.5 from [its C source](https://github.com/lua/lua). The `lua/` submodule is [a SHA-256 copy](https://github.com/serprex/lua256), as git won't put a SHA-1 submodule in a SHA-256 repo.
  `layers/lua/test/run.sh` runs Lua's own tests
- luwa: needs base, built with lua. Lua with a JIT: the runtime in `/lib`, & the shim that runs it as `luwa` & `lua`.
  `layers/luwa/test/run.sh` checks that luwa builds itself to the same bytes

## From nothing

Building needs no assembler, awk or C compiler for the layers: `boot/` gets to `wa` & wawk from a 201 byte wasm file & source, & `wa` builds the rest.
Each step is built by the one before:

- `hex.wasm` turns hex into bytes, & is built from `hex.hex` by itself
- `h1.hex` adds names & lengths
- `w0.h1` reads `.w0`, the core of `.wa`, the layers' assembly language: no macros, GC types or `x.f`. It learns its instructions from the source
- `wa.w0` is `wa`, which reads [all of `.wa`](boot/readme.md). It builds wawk & the layers
- `layers/posix-c-dev/c17/c.awk` compiles a part of C to `.wa`. It builds yacc & lex, which write c17's parser & scanner, & then c17, which builds itself again. `layers/posix-c-dev/ld/link.wa` is the linker, in `.wa`: c17 has it in it, & the tool `ld` links the first c17. This is how c17 is always built, so no C compiler is needed

`sh boot/check.sh target/x86_64-unknown-linux-musl/release/waxhost target/boot` runs `wa`'s tests, has it build itself, & checks that every layer's tools are valid. It needs [wasm-tools](https://github.com/bytecodealliance/wasm-tools).

## In a browser

`web/` runs the same programs in a page, without the kernel or waxhost: `kernel.js` has the files, pipes & processes, & `proc.js` gives a program the imports `host/src/wasi.rs` does.
Each command is a worker. Files are gone when the page is reloaded.
With more than one `-l`, the page has a menu to pick a layer, & `?layer=lua` in its URL does too. `.github/workflows/web.yml` tests it & puts it on GitHub Pages.

```
./run.sh -w && python3 -m http.server -d target/web/posix/site
node web/node.js target/web/posix/site/posix.tar.gz sh /test/run.sh     the tests, in node
```

## Layout

- `kernel/` kernel, `x86_64-unknown-none`, built by `run.sh`
- `interp/` the wasm interpreter. `sh interp/test.sh DIR` runs the wasm spec's tests on it
- `jit/` the compiler to machine code, in `.wa`. Not used by waxos yet. `sh jit/test.sh WAXHOST DIR` tests it on Linux
- `host/` waxhost: WASI shims, processes & syscalls. It runs wasm with `interp/`, or on Linux with wasmtime when `WAXENGINE=wasmtime`, to compare them. With `WAXJIT=FILE` it compiles the programs that can be, `FILE` being what `wa jit/jit-x86.wa FILE` makes
- `luwa/`, `lua/` submodules
- `boot/` gets to `wa` & wawk from nothing
- `layers/` what goes in the image
- `web/` the page, its `build.sh`, & a runner for node
- `build.sh` builds layers' roots, in `target/waxos/LAYER/root`
- `run.sh` build & boot in QEMU
