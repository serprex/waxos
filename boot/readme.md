Build chain starts with a 201 byte wasm file. Each step is built by the one before:

- [h0](docs/h0.md) turns hex into bytes, & builds itself
- [h1](docs/h1.md) adds names & lengths, enough to write an assembler in
- [w0](docs/w0.md) reads `.w0`, the core of `.wa`
- [wa](docs/wa.md) reads all of `.wa`, a macro assembly language for wasm. It's written in `.w0`, so it can build itself too

[Seeds](docs/seed.md) boot this chain with no host at all. A seed is a few KB of machine code that runs the first steps, for x86, ARM64 & RISC-V.

## What's here

- `docs/` describes each language, & the wasm a seed has to run
- `boot.sh` runs the chain on this computer, for tests
- `k1.sh` runs a command in waxos on Linux, with nothing built before: `./boot/k1.sh CMD ..`. It runs the chain there, & `k1build` builds the posix layer with that. `BUILD=node` has it in node
- `k1build.wa` builds layers, in waxos. `build.sh` starts it, & k1 finds its os with it
- `js/` has `host.js`, which runs one wasm program in node
- `seed/` has the seeds, a loader for UEFI, & `k0`, the compiler to machine code that they go on with
- `test/` has a small file for each part of `.wa`, with the bytes it should give in a `.hex`. `bad.txt` has what each error looks like

## Tests

```
./boot/check.sh                                       # all of the chain, with wasm-tools
./boot/test/run.sh $PWD/boot/js/host.js wa            # only wa's tests, with WAXBIN=$PWD/out/boot/bin
./boot/test/run.sh -w $PWD/boot/js/host.js wa         # writes the .hex files again, when a change to them is meant. Check their diff
./boot/seed/test.sh                                   # the seeds, in QEMU
./boot/test/self.sh                                   # waxos builds layers in itself, on Linux & in QEMU
```
