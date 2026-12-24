`run.sh` boots a small seed in QEMU, which builds a compiler, `wa` & then the kernel, in `kernel/`, from source. Its files are in memory.
The kernel compiles wasm to machine code & runs it in ring 0. It's a Linux program too, on x86-64, & that builds the layers, so building takes no Rust.
In node it runs on the page's JS, & tests compare what the two do.

POSIX layer's tools are WASI programs, written in [wawk](layers/wawk) (awk) or [`.wa`](boot/readme.md), a macro assembly language for wasm.

```
./run.sh                          the posix layer, & its sh
./run.sh -l LAYER                 pick a layer
./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status
./run.sh -n                       only build; the root is in out/waxos/LAYER/root
./run.sh -w                       build the web page, in out/web/LAYER/site
./run.sh -w -l posix -l lua       a web page with a menu of layers; the first is the default
CPU=arm64 ./run.sh ...            on ARM64, or riscv, emulated by QEMU
CPU=linux ./run.sh ...            without QEMU, as a program on Linux
CPU=wasm ./run.sh ...             in node. The kernel is wasm there, & so is what it compiles programs to
CPU=linux ./run.sh -r DIR ...     the same, in this computer's own DIR. What's changed there changes for real. wasm can do that too
QEMUFLAGS='-s -S' ./run.sh ...    more flags for QEMU
BUILD=node ./run.sh ...           builds in node, for when a change to the kernel has broken it
./run.sh -q ...                   builds nothing, & uses what the last -n left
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
- self: needs posix. What `build.sh` needs to build the layers inside waxos: this repo's source in `/src/waxos`, & a `waxrun` script that runs the tools it's told to.
  `layers/self/test/run.sh` checks that waxos builds luwa, & all it's built with, to the same bytes in node, in QEMU & on Linux
- lua: needs base wash, built with posix-c-dev. Lua 5.5 from [its C source](https://github.com/lua/lua). The `lua/` submodule is [a SHA-256 copy](https://github.com/serprex/lua256), as git won't put a SHA-1 submodule in a SHA-256 repo.
  `layers/lua/test/run.sh` runs Lua's own tests
- luwa: needs base, built with lua. Lua with a JIT: the runtime in `/lib`, & the shim that runs it as `luwa` & `lua`.
  `sh boot/k1.sh sh layers/luwa/test/run.sh` checks that luwa builds itself to the same bytes

## From nothing

Building needs no assembler, awk or C compiler for the layers: `boot/` gets to `wa` & wawk from a 201 byte wasm file & source, & `wa` builds the rest.
Each step is built by the one before:

- `hex.wasm` turns hex into bytes, & is built from `hex.hex` by itself
- `h1.hex` adds names & lengths
- `w0.h1` reads `.w0`, the core of `.wa`, the layers' assembly language: no macros, GC types or `x.f`. It learns its instructions from the source
- `wa.w0` is `wa`, which reads [all of `.wa`](boot/readme.md). It builds wawk & the layers
- `layers/posix-c-dev/c17/c.awk` compiles a part of C to `.wa`. It builds yacc & lex, which write c17's parser & scanner, & then c17, which builds itself again. `layers/posix-c-dev/ld/link.wa` is the linker, in `.wa`: c17 has it in it, & the tool `ld` links the first c17. This is how c17 is always built, so no C compiler is needed

`sh boot/check.sh` runs `wa`'s tests, has it build itself, & checks that every layer's tools are valid. It needs [wasm-tools](https://github.com/bytecodealliance/wasm-tools).

## In a browser

`js/` runs the same programs in a page, without the kernel. Files, pipes & processes are `os/`, in wasm, which only `kernel.js` calls. It starts a worker for each command, where `proc.js` gives a program its imports, & sends `kernel.js` the calls that are for os.
Files are gone when the page is reloaded.
With more than one `-l`, the page has a menu to pick a layer, & `?layer=lua` in its URL does too. `.github/workflows/web.yml` tests it & the kernel, & puts it on GitHub Pages.

```
./run.sh -w && python3 -m http.server -d out/web/posix/site
node js/node.js out/web/posix/site/posix.tar.gz sh /test/run.sh     the tests, in node
node js/node.js -r DIR out/web/posix/site/posix.tar.gz              sh in this computer's own DIR. What's changed there changes for real
```

## Layout

- `kernel/` the kernel, in `.wa`, which `run.sh` boots. It uses all of an x86's cores & up to 8 of an ARM64's, each with a kernel of its own; RISC-V has one so far. `sh kernel/test.sh` tests it in QEMU, on Linux & in node. `linux/` has what it needs as a program on x86-64 Linux: its cores are processes, & the seed is the one QEMU boots. There it can reach the computer's own files, which `sh kernel/linux/test.sh` tests, or with `node` after it those `js/node.js` reaches. `wasm/` has what it needs on an engine for wasm, with `boot/seed/js/` as its seed. What's for one CPU is in `x86/`, `arm64/` & `riscv/`, the last two for QEMU's virt machines
- `os/` files, fds, pipes, processes, signals & the terminal, in `.wa`, for any host. `js/` & `kernel/main.wa` use it. `sh os/test.sh` tests it, on Linux & in QEMU
- `jit/` the compiler to machine code, in `.wa`. The kernel has it. What's for one CPU is in `x86/`, `arm64/` & `riscv/`, & `wasm/` makes wasm. `sh jit/tests/test.sh DIR` runs the wasm spec's tests & others on it, in k1 on each CPU
- `luwa/`, `lua/` submodules
- `boot/` gets to `wa` & wawk from nothing. `sh boot/k1.sh CMD ..` runs a command in waxos on Linux, in this dir, & `build.sh` runs itself so
- `layers/` what goes in the image
- `js/` the page, its `build.sh`, & a runner for node
- `build.sh` builds layers' roots, in `out/waxos/LAYER/root`
- `run.sh` build & boot in QEMU, or run on Linux
