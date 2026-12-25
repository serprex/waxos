`run.sh` boots a small seed in QEMU, which builds a compiler, `wa` & then the kernel, in `kernel/`, from source. Its files are in memory.
The kernel compiles wasm to machine code & runs it in ring 0. It's a Linux program too, on x86-64, & that builds the layers, so building takes no Rust.
It's also wasm itself, which is how it runs in a page & in node. There it compiles programs to other wasm.

POSIX layer's tools are WASI programs, written in [wawk](layers/wawk) (awk) or [`.wa`](boot/readme.md), a macro assembly language for wasm.

```
./run.sh                          Waxwing, the distro, & its sh
./run.sh -l LAYER                 pick a layer, or a candle, as lua, whose prompt it starts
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
./run.sh -d -l doom -- doom       with a window, gamepads & sound, in QEMU. ARM64 & RISC-V can do it too, but there Doom is slow
CPU=linux ./run.sh -g FILE -a FILE   what programs show goes to a PPM file, & what they play to a WAV file. wasm can do that too
./run.sh -q ...                   builds nothing, & uses what the last -n left
```

`^C` goes to waxos. `^A x` stops QEMU.

With `run.sh` files are gone when waxos ends. `seed.sh` makes a dir with a waxos whose files last, & which needs nothing of this repo:

```
CPU=linux ./seed.sh ~/wax         ~/wax/run.sh starts it. Its files are in ~/wax/root, so ~/wax/root/bin/sh is its /bin/sh
./seed.sh -l sqlite ~/wax         the same in QEMU, with a layer or candle. Its files are in ~/wax/volume, a disk image
~/wax/run.sh ls -l /              runs one command, & exits with its status
```

With waxwing or a candle, `fetch` is there too, so `wick build` works in it. A second `seed.sh` for the same dir gives it a new kernel, & leaves `root` or `volume` as it is. `sh kernel/tests/last.sh` tests this.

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
- posix-c-dev: needs posix-sw-dev. `c17`, a C compiler & linker that builds itself, `yacc`, `lex`, `ctags` & a C library with sockets: `AF_UNIX`, TCP & UDP.
  127.0.0.1 is waxos itself, not the computer it runs on. All else is reached through that computer, with `CPU=linux`, `CPU=wasm` & in QEMU, where waxos has its own TCP/IP; the page has no network yet.
  What listens on 0.0.0.0 can be reached from outside too. Names are looked up in `/etc/hosts`, then by DNS, see `/etc/resolv.conf`.
  `sh kernel/tests/net.sh` tests it on Linux, in node & in QEMU
- posix-xsi: needs posix-upe posix-c-dev. What XSI adds: `cal`, `compress`, `fuser`, `ipcs` & `ipcrm`, `link` & `unlink`, `nl`, its C functions, & an `echo` that knows `\n` & replaces posix's
- posix-xsi-dev: needs posix-xsi. SCCS (`admin`, `get`, `delta`, `sccs` & the rest), `cflow` & `cxref`
- waxwing: needs posix-xsi. Where waxos ends & a distro starts: `wick`, which builds & installs [candles](candles/readme.md), programs that aren't part of waxos, & `box`, which each of them runs in.
  In a box `/` is another dir, & files, processes & the network outside it can't be reached. `./run.sh -l sqlite` goes straight to SQLite, as `wick run sqlite` does, & with `-- sh` to sh. `lua`, `luwa`, Lua with a JIT, & `doom` are candles too.
  `./run.sh -l fetch` has `fetch` in it, which gets a file over https when its SHA-256 is known. `wick build` gets sources with it.
  Its C library has a screen, keys, a mouse, gamepads & sound too: `<waxos/screen.h>` & `<waxos/sound.h>`. They work in the page, & with `./run.sh -d` in QEMU. With `-g` & `-a` there's only the picture & sound. `doom` is a candle that uses them.
  `sh kernel/tests/dev.sh` tests them. For `-d` QEMU needs its virtio-gpu, a window, SDL's or GTK's, & something for sound, as PipeWire's. In Arch these are
  `qemu-hw-display-virtio-gpu-pci` (or for ARM64 & RISC-V without `-pci`), `qemu-ui-sdl` & `qemu-audio-pipewire`. GTK's window can't hold the mouse on Wayland
- self: needs posix. What `build.sh` needs to build the layers inside waxos: this repo's source in `/src/waxos`, & a `waxrun` script that runs the tools it's told to.
  `layers/self/test/run.sh` checks that waxos builds luwa, & all it's built with, to the same bytes in node, in QEMU & on Linux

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

The page, in `js/`, runs the same kernel, in a worker. `boot/seed/js/seed.js` builds it from source there each time, as the seeds for other CPUs do. The browser has to have JSPI, WebAssembly's JavaScript Promise Integration.
Files are gone when the page is reloaded, or when the shell ends.
With more than one `-l`, the page has a menu to pick a layer, & `?layer=lua` in its URL does too. `.github/workflows/web.yml` tests it & the kernel, & puts it on GitHub Pages.

```
./run.sh -w && python3 -m http.server -d out/web/waxwing/site
./run.sh -w -l doom                               the same with Doom, whose levels are Freedoom's
CPU=wasm ./run.sh -l posix -- sh /test/run.sh     the posix tests, on the same kernel in node
```

`js/node.js` runs programs in node without the kernel. It's only there to build when a change has broken the kernel, & to check the kernel against.
