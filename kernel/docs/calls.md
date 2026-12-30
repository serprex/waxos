Who calls whom, & what each is called.

- k1 is the kernel, in `kernel/`. It compiles programs, runs them, & has their memory
- os is a wasm program that k1 runs, on core 0 only. It has files, processes, sockets, & the like. It's in `layers/os/`
- Compiled code is what k1 makes of a program

| From | To | Word | Examples |
|---|---|---|---|
| a program | os | syscall | `fd_read`, `__wax_mmap` |
| compiled code | k1 | helper | `mem_far`, `helped` |
| os | k1 | host call | `host_seg`, `con_out` |
| k1 | os | export | `call`, `tick`: see `os_exports` in `kernel/os.wa` |

## Syscall or helper

A program makes a syscall by name, through an import. A helper is part of what a wasm instruction does, & the program can't see that there is one.
So a load from a page of mmap's is still `i32.load`, though it takes a helper.

## Syscalls

All of them get to `do_sys` in k1 first. It answers some by itself, such as `args_get` & `random_get`. Those are syscalls too: who answers doesn't matter to the program.
The rest go to core 0 as a message, see `kernel/host.wa`, & there k1 calls an export of os with it. The program waits for the answer.

mmap needs both. os finds the file, & has k1 make a segment of it with a host call. Then k1 changes the program's pages.

## Helpers

- `helped` in `kernel/run.wa` does what's too long for compiled code, such as `memory.copy`, `table.grow`, & `throw`
- `mem_far` in `kernel/wasm/maps.wa` finds where the bytes of mmap's pages are, when k1 is wasm. Page tables do that on other CPUs

A helper can need os: `memory.atomic.wait32` is an instruction, but os has the list of who waits.

## Host

In os's source the host is k1. In a program's, say os or k1, or waxos when it's both.
