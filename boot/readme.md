# From nothing to wawk

Build chain starts with 201 byte wasm file. `boot.sh` runs them, & `build.sh` runs that.
On Linux `k1.sh` starts waxos to do that in, with nothing built before: `./boot/k1.sh CMD ..` runs any command so, in the top dir. `start.sh` is its part inside waxos.

- `hex.wasm` turns hex into bytes, & can be built from `hex.hex` by itself
- `h1.hex` adds enough capabilities to evolve hex into assembler with macros etc
- `w0.h1` reads `.w0` subset of `.wa`: no macros, `include`, GC types or `x.f`. It writes no names, & knows no instructions but those the source tells it with `ops`.
  `ops` comes first in the source, or after `dataspan`, which has to be before what goes in it
- `wa.w0` is `.wa` assembler written in `.w0`, so it can build itself too. It starts with the table of all instructions, for `w0` & for itself

`wa` builds [wawk](../layers/wawk) & the rest of what's in `.wa`:

```
wa a.wa a.wasm              # a.wa & all it includes make one module
wa a.wa >a.wasm             # the same
./boot/check.sh      # test all this, with wasm-tools
./boot/test/run.sh $PWD/boot/js/host.js wa            # only wa's tests, with WAXBIN=out/boot/bin
```

On an error it writes `file:line: what's wrong`, exits with 1, & leaves `a.wasm` as it was. For what comes from a macro, it's the line the macro is used on.

`js/` runs wasm in node: `host.js` one program, & `node.sh` a command in waxos, as `k1.sh` does on Linux.

`test/` has a small file for each part of the language, with the bytes it should give in a `.hex`, & `bad.txt` has what each error looks like.
`test/ops.wa` has every op. When a change to the bytes is meant, `run.sh -w $PWD/boot/js/host.js wa` writes the `.hex` files again. Check their diff.

`seed/` boots this chain with no host at all. A seed is a few KB of machine code that runs hex, h1 & w0 in QEMU. There's one for x86, ARM64 & RISC-V.
It goes on with `k0`, a compiler to that CPU's machine code that runs wa.
The x86 one is a Linux program too, `seed TAPE`, for a kernel that can still run 32 bit programs.

- `asm.wa` makes wa an assembler for machine code: labels, & a program that writes hex
- `x86/`, `arm64/` & `riscv/` have for that CPU: `ins.wa`, its instructions, `seed.wa` & `k0.wa`
- `seed.hex` there is made from `seed.wa` by `hex.sh`, & is all that's needed to build a seed. ARM64 & RISC-V share `risc.wa`
- `k0.w0` is what k0 does on all of them. The CPU's own `k0.w0` goes after it, in the same text, with the code for each instruction
- `k0.sh` makes those from each `k0.wa`. All share `k0-text.wa`, & ARM64 & RISC-V `k0-risc.wa`. Only x86's is in git: on Linux waxos starts with it, & then makes it again.
  If a change to `k0.wa` breaks it so that waxos can't start, `git checkout boot/seed/x86/k0.w0` has the old one back. The same goes for `kernel/linux/ops.wa`

`js/` is the seed where there's a JS engine, which runs wasm by itself. So there's no k0 on its tape, & it's in JS, not in hex. `seed.js` does what a seed & k0 do, &
`node.js` runs it in node: `boot/seed/js/node.js TAPE`. Its part of the kernel is `kernel/wasm/`, & what that asks of it is imported from `k0`:
modules made of code, other stacks, sleep, the clock & the console.

```
./boot/seed/test.sh  # boots all, & compares what they make with what Linux does. Add x86, arm64 or riscv for only that
./boot/seed/hex.sh $PWD/boot/js/host.js out/boot   # after a change to a seed.wa or what it includes, writes each seed.hex again
```

## The assembly language

Source is whitespace separated tokens, lines don't matter. `#` starts a comment.
`"text"` & `'c'` are single tokens, with escapes `\n \t \r \0 \\ \" \' \xHH`.

### Before assembly

- `include "file"` reads a file, relative to the including file. Each file is read once
- `const NAME token` replaces each later token `NAME` with `token`
- `const? NAME token` is the same, but only when there's no const `NAME` yet. A `const NAME` after it is an error
- `when N` leaves out what comes after it when N is 0, up to the next `when`. What's left out still has to have whole strings & `( )`.
  It can be anywhere but in the `{ }` of an `enum`, `header`, `oneof` or `rec`.

```
const? DEBUG 0             # const DEBUG 1 include "main.wa" has it on
when DEBUG
func check ..
when 1
```

- `enum [start] { A B C }` consts counting up, from 0 when start isn't given
- `macro NAME p1 p2 { body }` defines a macro. `NAME x y` puts in its body with `@p1` replaced by `x` & `@p2` by `y`,
  also within a token: `=@p1`, `$@p2.top`. An arg written `{ tokens }` is several tokens, used where a body token is just `@p`.
  `@@` becomes a number new to each expansion, for labels. Macros are expanded wherever they appear, including in args
- `oneof v { A B C }` is 1 when v, one token, equals one of the constants, else 0. With 3 or more constants
  within 32 of each other it tests a bit of a mask, else it compares v with each

### Numbers in ( )

`(N 8 * tab +)` is a number, worked out by `wa`. It's written as code is, & can be anywhere a number can, but not where a float is wanted:

```
const RECSZ (FIELDS 4 * 8 +)
reserve tab (N RECSZ *)
i RECSZ * i32.load offset=(tab 4 +)     # field 4 of record i
```

- It has numbers, chars, consts, names of `data` & `reserve` for their address, & the ops `+ - * /u & | ^ << >>u ! == !=`. No macros.
  A `( )` can be in another, & `@p` in one is replaced
- It's worked out in 64 bits, & then has to fit where it's used
- It ends on the line it starts on
- `at=`, `dataspan`, `enum`, `oneof`, `case` & the size of a `reserve` can't use addresses. Nor can anything in an `object`, where they aren't known yet
- `offset=` is added to the address without wrapping round, so `i i32.load offset=(tab)` traps when `i` is negative, where `i tab + i32.load` doesn't

### Declarations

```
type NAME func:results.. [open] [sub=SUPER] params
type NAME struct [open] [sub=SUPER] { [mut] field:type .. }
type NAME array [open] [sub=SUPER] [mut] elemtype
rec { types.. }
func NAME:results.. p:type ..  code.. end
func NAME:FUNCTYPE p ..  code.. end
import func NAME:results.. "module" "field" params
import global NAME:type "module" "field" [fixed]
import memory NAME[:i64] "module" "field" min [max] [shared]
import table NAME:[i64:]type "module" "field" min [max]
import tag NAME "module" "field" params
global NAME:type [fixed] [= code.. end]
string NAME type "text"
tag NAME params
memory NAME[:i64] min [max] [shared]
data NAME [mem=MEMORY] [at=offset] "text" or bytes..
data NAME passive "text" or bytes..
table NAME:[i64:]type min [max] [= code.. end]
table NAME:[i64:]type { items.. }
elem NAME:type [table=TABLE at=offset] { items.. }
custom "name" [before=section] "text" or bytes..
ops NAME [at=offset] "text" or bytes..
dataspan FROM TO
reserve NAME size
export NAME ["as"]
start NAME
object
header NAME { f1 f2 .. }
```

A type comes after the name it's for & a `:`. Results are types too: `func f:i32 a:i32` gives an i32, `func f:i32:i64` an i32 & an i64,
& `func f` nothing. Globals can be set, unless they're `fixed`.

Where a func's results go, imported ones & tags included, can be the name of a func type instead, declared anywhere. A func then
has just a name for each of its params, before its code: `type cb func:i32 i32`, `func f:cb a a 1 + end`. It's how to pick between types
that look the same.

`data` is put in memory when the module starts. Without `at=` it goes one after another, in the order it's
declared, in the memory from FROM up to TO of `dataspan`. `reserve` sets aside size
bytes there, from a multiple of 8, with nothing put in them. Two of these that overlap are an error, but
addresses in consts aren't checked.

`at=` with nothing after it takes code up to its `end`, as a global does: `data d at= base 16 + end "text"`. That `d` has no address in code. Nor
has `passive` data, which waits for `memory.init` or `array.new_data`.

There can be many memories. Imported ones come first, then in the order they're declared. The first is the one meant when nothing says which,
& the one `dataspan` & `reserve` are for. Data in another needs `at=`. A memory with `:i64` has i64 addresses, & so do its data's names in code.
`shared` memory needs a max.

A table is made of refs, all null unless there's a `=`, which types like `&T` need. `table t:funcref { f g }` is as large as its items, & has them
from the start. An item is a func's name, or `=` & code up to `end`. An `elem` is a list of items to put in a table, when the module starts if it has
`table=` & `at=`, & else with `table.init` or `array.new_elem`. `at=` is as in `data`.

`custom` makes a custom section. They come last, but for the name section, or with `before=` go before one of `type import func table memory tag
global export start elem code data`, even if the module has no such section.

`ops` is data that also adds instructions, for those `wa` doesn't have: `ops more "=fd100- i8x16.relaxed_swizzle \0"`.
`=fd100` is the first one's opcode in hex, with its prefix, & those after it count up. Then comes a char for what follows them, `-` being nothing.
The table at the top of `wa.w0` has the rest. For loads & stores it's `0` to `4`, for one aligned to 2 to that. Each word ends in a space, & the last is `\0`.

`object` makes a module for a linker, in place of a program. Its memory is imported from `env`, & `data` & `reserve` are
globals: `__memory_base`, imported too, + a place in the module's own data. So they can't be used in a `const`, & `data at=`,
`dataspan`, `memory`, `table`, `elem`, `passive`, `start`, `tag` & `header` can't be used, but a table can be imported. Custom section `waxlink` has the size & alignment of each. Only what has an
`export` can be seen from outside.

`rec` puts types in a group of their own. Those groups come before all other types, so they can only name types in them, or in a `rec` before.
Other types that name each other, & those of a module with a `header`, are all in one group. A module with a `header` can't have a `rec`. A type in a group is only the same as
another module's when their whole groups are. Without a group, func types are the same whenever they look the same, so
modules can share funcs with no wrapper around them.

`header` makes data for a module built at run time: `NAME_types` holds this module's types & `NAME_imports`
an import section of f1 f2 .. from module "rt", so it can share our types & call those funcs.
Each f is exported, & `NAME_f` is a const of its index there, `NAME_count` how many.

Value types are `i32 i64 f32 f64 v128`, `&T` for a ref & `?T` for a nullable ref, `T` being a type's name or
`any eq i31 struct array func extern none noextern nofunc exn`, & the short forms `anyref eqref` etc.
Fields can also be `i8 i16`. A sub struct starts with its super's fields, its own follow.

Types can refer to each other in any order, & func types with the same signature are the same type,
unless they're in a `rec`, or have `open` or `sub=`. A super type comes before its sub types & is marked `open`.

A global without `=` starts as 0 or null.

`string` is a global holding an array of the text, `type` being an array of i8. It's made once, so use it for text
needed often, & don't write to it. `strlit` makes a new array each time, but takes less room for long text.

### Code

Instructions are written as in the text format, `local.get x`, `struct.get node next`, `br_if $done`, operands after the op.
Ops with no `$label` use numbers for depth. On top of those:

- i32 ops have short names: `+ - * /s /u %s %u & | ^ << >>s >>u == != <s <u >s >u <=s <=u >=s >=u`, & `!` is `i32.eqz`. So `a 1 +` is `a 1 i32.add`
- `5` `-1` `0x10` `'a'` push an i32, `1.5` `1e22` `0x1.8p3` an f64. `f64.const` & `f32.const` also take `inf`, `nan` & `nan:0x4`, which has the NaN's bits. `'ab'`, up to 4 bytes, is the number a load of
  those bytes gives: `p i32.load16_u '--' ==`
- `x` gets local or global x, or calls function x, or pushes the address of reserve x, or of data x.
  A local hides data of the same name, a global or function can't share its name
- `x.f` gets field f of the struct in local or global x, by x's type. `x.f.g` goes on to field g of that, & so on
- `=x` sets local or global x, `:=x` tees local x
- `local x:i32 y:?node` declares locals, anywhere in a function
- `block:i32 $l`, `loop $l`, `if:i32:i32`, `block:NAME`: label & types are optional. NAME is a func type, for blocks with params
- `else cond then .. end` is else if: `then` is an if that takes up the rest of the else, & its `end` also ends the outer if
- `while $l cond do .. end` is a loop that runs while cond is true: `loop $l cond if .. br $l end end`. `$l` is optional, `br $l` in the body goes round again
- `for $l i bound.. do .. end` is `while i bound.. <s do .. i 1 + =i end`, i being a local or global i32.
  `$l` is optional, `br $l` in the body goes on to the next i
- `switch $l value.. case A .. case B case C .. default .. end` is a `br_table` on the i32 value. Cases are
  constants, one after another share a body. Each body ends with a `br` out of the switch, unless it ends with
  `return`, `unreachable` or `br`. With no default, other values go past the `end`. `$l` is optional, the switch's
  end. Cases should be close together, as the table has an entry for each value from the least to the most
- `br_table $a,$b,$default`
- `throw TAG`, & `try_table:types.. $l catch TAG $c catch_all $c .. end`, also `catch_ref` & `catch_all_ref`.
  A catch's label counts from outside the try_table
- `ref.cast &T` / `ref.cast ?T`, same for `ref.test`, `br_on_cast $l ?eq &T`
- `select.t type` is typed select
- `call_indirect TABLE TYPE`. Ops on tables always name theirs: `table.get t`, `table.copy TO FROM`, `table.init TABLE ELEM`, `elem.drop ELEM`,
  `array.new_elem TYPE ELEM`
- `memory.size`, `memory.grow`, `memory.fill` & `memory.init DATA` take `mem=M`, & `memory.copy` takes `mem=TO,FROM`. `data.drop DATA`
- loads & stores take `offset=N` `align=N` `mem=M`. Atomics can't have another `align=` than their size. For a table at a fixed address, `i 2 << i32.load offset=(tab)`
- SIMD ops are all there, relaxed ones too. `v128.const i8x16 ..` takes a number for each lane, shapes being
  `i8x16 i16x8 i32x4 i64x2 f32x4 f64x2`. `i8x16.extract_lane_u 3`, `i8x16.shuffle` & 16 lanes,
  `v128.load8_lane offset=N 3`. No shorthand for these: `0 i8x16.splat` is 16 zero bytes
- `typeidx T` & `datalen D` push an i32 of a type's index & a data segment's length
- `strlit T "text"` makes an array T (of bytes, or wider) from a data segment holding the text.
  To name the text use a const: `const HI "hi"`, then `strlit bytes HI`

The module gets a name section with the names of all that has one, labels & locals too, so engine errors &
stack traces read in the source's names.
