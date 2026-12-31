`run.sh` boots a small seed in QEMU, which builds a compiler, `wa` & then the kernel, in `kernel/`, from source. Its files are in memory.
The kernel compiles wasm to machine code & runs it in ring 0. It's a Linux program too, on x86-64, & that builds the layers.
It's also wasm itself, which is how it runs in a page & in node. There it compiles programs to other wasm.

POSIX layer's tools are WASI programs, written in [wawk](layers/wawk) (awk) or [`.wa`](boot/docs/wa.md), a macro assembly language for wasm.

```
./run.sh                          Waxwing, the distro, & its sh, with fetch & btget
./run.sh -l LAYER                 pick a layer, or a candle
./run.sh -- wawk 'BEGIN { print 1 }'   run one command & power off, exiting with its status
./run.sh -n                       only build; the root is in out/waxos/LAYER/root
./run.sh -w                       build the web page, in out/web/LAYER/site
./run.sh -w -l waxwing -l posix   a web page with a menu of layers; the first is the default
CPU=arm64 ./run.sh ...            on ARM64, or riscv, emulated by QEMU
CPU=linux ./run.sh ...            without QEMU, as a program on Linux
CPU=wasm ./run.sh ...             in node. The kernel is wasm there, & so is what it compiles programs to
CPU=waxos ./run.sh ...            in waxos in waxos: that wasm kernel is a program in waxos on Linux
CPU=linux ./run.sh -r DIR ...     the same, in this computer's own DIR. What's changed there changes for real. wasm & waxos can do that too
QEMUFLAGS='-s -S' ./run.sh ...    more flags for QEMU
BUILD=node ./run.sh ...           builds in node, where the kernel is wasm
CPU=linux ./run.sh -g FILE -a FILE   what programs show goes to a PPM file, & what they play to a WAV file. wasm & waxos can do that too
./run.sh -q ...                   builds nothing, & uses what the last -n left
./run.sh -u ...                   boots from UEFI firmware, as a PC does. It needs OVMF
```

`^C` goes to waxos. `^A x` stops QEMU.

Only the candles `fetch` & `btget` are here. For the others, as Lua & Doom, have `CANDLES` be the whole path of `candles/` in a clone of [chandlery](https://github.com/serprex/chandlery)

Or `wick refresh` & `wick add lua` in waxwing, as `./run.sh` has `fetch` & `btget`.

`-d` needs QEMU's virtio-gpu, a window, & sound. In Arch: `qemu-hw-display-virtio-gpu-pci` (without `-pci` for ARM64 & RISC-V), `qemu-ui-sdl`, & `qemu-audio-pipewire`.

`./run.sh -u -n` leaves `out/waxos/LAYER/uefi`. Copy what's in it to a USB stick with FAT, & a PC with UEFI can start waxos from it, with Secure Boot off. It has a screen & a PS/2 keyboard, as most laptops do. USB keyboards aren't supported yet, & no real PC was tried yet. Files are in memory.

With `run.sh` files are gone when waxos ends. `seed.sh` makes a dir with a waxos whose files last, & which needs nothing of this repo:

```
CPU=linux ./seed.sh ~/wax         ~/wax/run.sh starts it. Its files are in ~/wax/root, so ~/wax/root/bin/sh is its /bin/sh
./seed.sh -l posix ~/wax          the same in QEMU, with another layer or a candle. Its files are in ~/wax/volume, a disk image
~/wax/run.sh ls -l /              runs one command, & exits with its status
```

With waxwing or a candle, `fetch` & `btget` are there too, so `wick` can get sources & candles in it. A second `seed.sh` for the same dir gives it a new kernel, & leaves `root` or `volume` as it is. `./kernel/test/last.sh` tests this.

## Layers

What you get at the prompt comes from a layer picked at build time: a dir in `layers/`, which `build.sh` builds. `boot/k1build.wa` describes its `layer` file. From posix up, waxos can rebuild the layers it has: `cd /src/waxos && sh build.sh posix`.

- os: files, processes, sockets, & the like, which all other layers run on
- base: includes & dirs that all layers share
- wawk: [awk](layers/wawk/readme.md), & `wa`, the assembler for `.wa`
- wash: the shell, as `wash` & `sh`
- posix: POSIX.1-2024 minus the optional groups
- posix-upe: User Portability Utilities, as `vi`, `mailx`, `man`, & job control & history in sh
- posix-sw-dev: `ar`, `make`, `nm`, & `strip`
- posix-c-dev: `c17`, `yacc`, `lex`, `ctags`, `xgettext`, & a C library
- posix-xsi: XSI's utilities & C functions
- posix-xsi-dev: SCCS, `cflow`, & `cxref`
- waxwing: distro. `wick` builds & installs [candles](candles/readme.md), programs that aren't part of waxos, & `box` runs one apart from the rest. The default repository is [chandlery](https://github.com/serprex/chandlery).

## From nothing

Building needs no assembler, awk or C compiler for the layers: `boot/` gets to `wa` & wawk from a 201 byte wasm file & source, & `wa` builds the rest.
Each step is built by the one before:

- `h0.wasm` turns hex into bytes, & is built from `h0.h0` by itself
- `h1.h0` adds names & lengths
- `w0.h1` reads `.w0`, the core of `.wa`, the layers' assembly language: no macros, GC types or `x.f`, & only i32 has short ops
- `wa.w0` is `wa`, which reads [all of `.wa`](boot/docs/wa.md). It builds wawk & the layers
- `layers/posix-c-dev/c17/c.awk` compiles a part of C to `.wa`. It builds yacc & lex, which write c17's parser & scanner, & then c17, which builds itself again. `layers/posix-c-dev/ld/link.wa` is the linker, in `.wa`: c17 has it in it, & the tool `ld` links the first c17. This is how c17 is always built, so no C compiler is needed

`./boot/check.sh` runs `wa`'s tests, has it build itself, & checks that every layer's tools are valid. It needs [wasm-tools](https://github.com/bytecodealliance/wasm-tools).

`./cover/run.sh ./run.sh -l posix/test` runs tests with a kernel that marks what ran, & makes a page of it: `out/cover/coverage.html`. `./cover/suite.sh` does so with all of the kernel's & layers' tests. That's with `CPU=linux`. `CPU=x86`, `arm64`, `riscv` & `wasm` add what ran in QEMU & node to the same page.

## In a browser

The page, in `js/`, runs the same kernel, in a worker. `boot/seed/js/seed.js` builds it from source there each time, as the seeds for other CPUs do. The browser has to have JSPI, WebAssembly's JavaScript Promise Integration.
Files are gone when the page is reloaded, or when the shell ends.
With more than one `-l`, the page has a menu to pick a layer, & `?layer=posix` in its URL does too.

```
./run.sh -w && python3 -m http.server -d out/web/waxwing/site
CPU=wasm ./run.sh -l posix/test                   the posix tests, on the same kernel in node
```

`js/node.js` runs programs in node without the kernel. It's only there to check the kernel against.
