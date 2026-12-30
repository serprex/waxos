A seed boots with nothing under it, & runs `h0`, [`h1`](h1.md), [`w0`](w0.md), & `k0`. `k0` is a compiler to that CPU's machine code, which can run `wa`, so a seed only needs the wasm in this doc.
It's what a seed for another CPU has to do. `x86/seed.wa` & `risc.wa`, for ARM64 & RISC-V, do all of it.

A seed can take it that a module is valid. It has to stop with an error where this says so, & can do anything for other wasm that isn't here.

## The tape

The tape is texts, each ended by a 0 byte. What comes after the last text is for `k0`, as a tar of files. The tape can end without a 0.

The seed has `h0.wasm` in it, & runs that first. Then, over & over:

1. The program reads the next text, & writes the next program
2. The seed goes past the end of that text, also if the program didn't read all of it
3. If what was written starts with `00 61 73 6d`, it's wasm, & is run as the next program
4. If not, it's machine code, & the seed jumps to it

A program that writes nothing is an error.

Texts on it are `h0.h0`, `h1.h0`, `w0.h1`, & `k0.w0` with the CPU's own `k0.w0` after it. An empty one follows, for `k0`. From there on `k0` runs programs, by the same rule.

## Modules

| section | what's needed |
|---|---|
| type | func types with one result at most. Counts fit in a byte. Params can be any number type, but only i32 ones are used |
| import | only funcs. Names are shorter than 128 bytes. `fd_read` & `fd_write` are known by their names, all others trap if called |
| func | |
| global | the start value is an `i32.const` |
| export | the last func exported is the one to start, whatever its name is. All but funcs can be skipped |
| code | locals start as 0 |
| data | only kind 0, put in memory at an `i32.const` |
| memory, data count & custom | can be skipped |

Tables, elem, & start aren't needed. Sections are found by their length, so the ones skipped need no parsing.

## Memory

- Each program has 48 MiB, whatever its memory section says, all 0 at the start
- It doesn't grow, & there's no `memory.size`
- Addresses aren't checked, & wrap at 4 GiB, so a program can reach what's outside its memory
- Loads & stores don't have to be aligned

`k0` & `dump.w0` rely on that to find what the seed keeps: 8 MiB before a program's memory is all that was written so far.
That's the output of each program, one after another, its length in 4 bytes before it, low byte first. A length of 0 ends them.
`h0.wasm` as the seed has it isn't there, but what `h0.h0` gave is, as the first.

## Instructions

All values are i32. An opcode that isn't here is an error, when the func is compiled.

| opcode | instruction | notes |
|---|---|---|
| `00` | `unreachable` | stops with an error |
| `02` `03` `04` | `block` `loop` `if` | type `40` or a value type. Types by number, which have params, are an error |
| `05` `0b` | `else` `end` | |
| `0c` `0d` `0f` | `br` `br_if` `return` | drops what the block left on the stack, but for its result |
| `10` | `call` | |
| `1a` `1b` | `drop` `select` | |
| `20` `21` `22` | `local.get` `local.set` `local.tee` | |
| `23` `24` | `global.get` `global.set` | |
| `28` `2d` `2f` | `i32.load` `i32.load8_u` `i32.load16_u` | the alignment is skipped |
| `36` `3a` | `i32.store` `i32.store8` | the same |
| `41` | `i32.const` | |
| `45` to `4f` | `i32.eqz`, `eq` `ne`, & `lt` `gt` `le` `ge`, each `_s` & then `_u` | |
| `6a` `6b` `6c` | `i32.add` `i32.sub` `i32.mul` | |
| `71` `72` `73` | `i32.and` `i32.or` `i32.xor` | |
| `74` `75` `76` | `i32.shl` `i32.shr_s` `i32.shr_u` | only the low 5 bits of the count are used |
| `fc 0a` | `memory.copy` | the two can overlap |
| `fc 0b` | `memory.fill` | |

There's no division, `br_table`, `call_indirect`, i64, or float. `i32.le_s` is the one here that none of the programs use.

Blocks can be nested 255 deep.

## Calls

Both take `fd iov n res`, & always give 0.

- `fd_read` reads the text, whatever fd is, to the first iovec only. It puts how many bytes in `res`: 0 at the end of the text, or of the tape
- `fd_write` writes all n iovecs. With fd 1 it's to the program's output, & with any other to the serial port, or stderr on Linux. It puts how many bytes in `res`

## Machine code

It has to run at any address. A seed may move it so that it's aligned. It gets:

| | x86 | ARM64 & RISC-V |
|---|---|---|
| its own address | `eax` | `A0` |
| what the machine gave the seed | `ebx`, the `hvm_start_info` | `A1`, the device tree |
| what stops QEMU, given 0 for success | | `A2` |
| the rest of the tape | `edi` | `A3` |
| the end of the tape | in the `hvm_start_info` | `A4` |

x86 is in 32 bit mode then. Addresses are physical ones, all in the first 4 GiB.

## Errors

The seed stops with status 1 & no message. On x86, QEMU makes that 3, & a success 1.

## The ones there are

They're in [`seed/`](../seed), & run in QEMU. The x86 one is a Linux program too, `seed TAPE`, for a kernel that can still run 32 bit programs.

- `asm.wa` makes wa an assembler for machine code: labels, & a program that writes hex
- `x86/`, `arm64/` & `riscv/` have for that CPU: `ins.wa`, its instructions, `seed.wa` & `k0.wa`
- `seed.h0` there is made from `seed.wa` by `h0.sh`, & is all that's needed to build a seed. ARM64 & RISC-V share `risc.wa`
- `k0.w0` is what k0 does on all of them, & has at its top what it does beyond this doc. The CPU's own `k0.w0` goes after it, in the same text, with the code for each instruction
- `k0.sh` makes those from each `k0.wa`. All share `k0-text.wa`, & ARM64 & RISC-V `k0-risc.wa`. Only x86's is in git: on Linux waxos starts with it, & then makes it again.
  If a change to `k0.wa` breaks it so that waxos can't start, `git checkout boot/seed/x86/k0.w0` has the old one back. The same goes for `kernel/linux/ops.wa`

```
./boot/seed/test.sh  # boots all, & compares what they make with what Linux does. Add x86, linux, arm64 or riscv for only that
./boot/seed/h0.sh $PWD/boot/js/host.js out/boot   # after a change to a seed.wa or what it includes, writes each seed.h0 again
```

`x86/uefi.wa` is the loader, a UEFI program with the x86 seed in it. It starts that on a PC as QEMU does, with an `hvm_start_info` & the file `tape` from the disk it's on.
The firmware may keep any of the memory from 1 to 64 MiB, where the seed, k0 & k1 go: page tables swap that with a piece the loader got elsewhere under 4 GiB.
It stops with a message if there's no such piece with room for 66 MiB & the tape. `h0.sh` writes its `uefi.h0`, also after a change to the seed.

`js/` is the seed where there's a JS engine, which runs wasm by itself. So there's no k0 on its tape, & it's in JS, not in hex. `seed.js` does what a seed & k0 do, &
`node.js` runs it in node: `boot/seed/js/node.js TAPE`. Its part of the kernel is `kernel/wasm/`, & what that asks of it is imported from `k0`:
k1's compiler with a memory of its own, modules made of code, other stacks, sleep, the clock & the console.
