The assembly language `wa` reads. It can write all of wasm 3.0, & threads. [`.w0`](w0.md) is the part of it that `w0` reads.

```
wa a.wa a.wasm              # a.wa & all it includes make one module
wa a.wa >a.wasm             # the same
```

On an error it writes `file:line: what's wrong`, exits with 1, & leaves `a.wasm` as it was. For what comes from a macro, it's the line the macro is used on.

Source is whitespace separated tokens, lines don't matter. `#` starts a comment.
`"text"` & `'c'` are single tokens, with escapes `\n \t \r \0 \\ \" \' \xHH`. One right after a `=` is part of the same token: `NAME="text"`.

## Before assembly

- `include "file"` reads a file, relative to the including file. Each file is read once
- `const NAME=token ..` replaces each later token `NAME` with `token`. It takes any number of them, up to the first token that's no `NAME=`.
  There's no blank after the `=`: `NAME=` alone is 1 more than the const before it, which has to be a number, or 0 when it's first
- `const NAME token` is one const, as `w0` has it
- `const? NAME=token` is one const, but only when there's no const `NAME` yet. A `const NAME=` after it is an error
- `when N` leaves out what comes after it when N is 0, up to the next `when`. What's left out still has to have whole strings & `( )`.
  It can be anywhere but in the `{ }` of a `header`, `oneof` or `rec`.

```
const RED= GREEN= BLUE=    # 0 1 2
const
	OPEN=16 CLOSE=         # 16 17
	READ=32 WRITE=         # 32 33
const HELLO="hello\n"
const? DEBUG=0             # const DEBUG=1 include "main.wa" has it on
when DEBUG
func check ..
when 1
```

- `macro NAME[p1 p2] { body }` defines a macro. `NAME[x y]` puts in its body with `@p1` replaced by `x` & `@p2` by `y`,
  also within a token: `=@p1`, `$@p2.top`, `@p1/2`. An arg written `{ tokens }` is several tokens, used where a body token is just `@p`, & so is another macro's `NAME[..]`.
  `@@` becomes a number new to each expansion, for labels. Macros are expanded wherever they appear, including in args
- There's no blank before the `[`, & one with no params is used as `NAME[]`. Without the `[` it isn't the macro, so a func or local can have the same name.
  That's also how to give a macro as an arg: `each[inc]`, where the body has `@f[x]`
- `oneof v { A B C }` is 1 when v, one token, equals one of the constants, else 0. With 3 or more constants
  within 32 of each other it tests a bit of a mask, else it compares v with each

## Numbers in ( )

`(N 8 * tab +)` is a number, worked out by `wa`. It's written as code is, & can be anywhere a number can, but not where a float is wanted:

```
const RECSZ=(FIELDS 4 * 8 +)
reserve tab (N RECSZ *)
i RECSZ * i32.load offset=(tab 4 +)     # field 4 of record i
```

- It has numbers, chars, consts, names of `data` & `reserve` for their address, & the ops `+ - * /u & | ^ << >>u ! == !=`. No macros.
  A `( )` can be in another, & `@p` in one is replaced
- It's worked out in 64 bits, & then has to fit where it's used
- It ends on the line it starts on
- A layout's name in it is its size, & `name.field` where that field is: `(16 line *)`, `offset=(line.len)`. The layout has to come first
- `at=`, `dataspan`, `oneof`, `case`, the size of a `reserve` & the const before a `NAME=` can't use addresses. Nor can anything in an `object`, where they aren't known yet
- `offset=` is added to the address without wrapping round, so `i i32.load offset=(tab)` traps when `i` is negative, where `i tab + i32.load` doesn't

## Declarations

```
type NAME func:results.. [open] [sub=SUPER] params
type NAME struct [open] [sub=SUPER] { [mut] field:type .. }
type NAME array [open] [sub=SUPER] [mut] elemtype
layout NAME[:LAYOUT] { field:type, field:void or a number of bytes .. }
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
reserve NAME size or LAYOUT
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

`ops` is data that also adds instructions, for those `wa` doesn't have: `ops more "=fd100- :vv:v i8x16.relaxed_swizzle \0"`.
`=fd100` is the first one's opcode in hex, with its prefix, & those after it count up. Then comes a char for what follows them, `-` being nothing.
`:vv:v` is what those after it take & give, `i I f F v` being i32, i64, f32, f64 & v128, & `a` an address. Without it, what comes after such an op in a func isn't checked.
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

`layout` says what's where in a record in memory, & `*NAME` is the type of its address:

```
layout line { text:i32 len:i32 next:*line kind:i8 3 }
func after:i32 p:*line   p.next.len end
```

- Fields go one after another with nothing between them. A number leaves out that many bytes, as the 3 above do to make the size 16.
  They can be `i32 i64 f32 f64 v128`, `i8 i16`, which are read as unsigned, or a `*` type, but no ref
- `name:void` names an offset, & adds nothing to the size. It can't be read or written, but `p (NAME.items) +` is the address of `items` in the `NAME` at `p`.
  A number after it is what takes space: `items:void 64` is 64 bytes with a name, & `at:void (line)` is as many as a `line` has
- To wasm a `*line` is an i32, & it can be used as one: `p 8 +` is an i32 again. An i32, or another layout's `*`, is only a `*line` after
  `as *line`: `i (line) * lines + as *line`. The number `0` is one too, for none
- `as i32` forgets the layout, for where the `*` would stick: `p as i32 let a` has `a` an i32, & `p as i32 q as i32 ==` compares two of different layouts
- Fields are read & written in the first memory, which needs i32 addresses
- `layout bold:line { .. }` starts with the fields of `line`, & its `*` can be used as a `*line`
- `reserve NAME LAYOUT` is room for one, & then `NAME.field` works too
- Func types that differ in a `*` aren't the same to `wa`, but they're written as one type, so wasm can't tell them apart

Types can refer to each other in any order, & func types with the same signature are the same type,
unless they're in a `rec`, or have `open` or `sub=`. A super type comes before its sub types & is marked `open`.

A global without `=` starts as 0 or null.

`string` is a global holding an array of the text, `type` being an array of i8. It's made once, so use it for text
needed often, & don't write to it. `strlit` makes a new array each time, but takes less room for long text.

## Code

Instructions are written as in the text format, `local.get x`, `struct.get node next`, `br_if $done`, operands after the op.
Ops with no `$label` use numbers for depth. On top of those:

- Ops have short names, & go by the types they're given: see below
- `5` `-1` `0x10` `1_000` `'a'` push an i32, or an i64 where one is wanted, `1.5` `1e22` `0x1.8p3` an f64. `f64.const` & `f32.const` also take `inf`, `nan` & `nan:0x4`, which has the NaN's bits. `'ab'`, up to 4 bytes, is the number a load of
  those bytes gives: `p i32.load16_u '--' ==`
- `x` gets local or global x, or pushes the address of reserve x, or of data x.
  A local hides globals & data of the same name
- `f/2` calls function f, which takes 2 values. The 2 has to be right.
  Only calls are written so, `ref.func f`, `call f`, `export f` & the like aren't
- `x.f` gets field f of the struct in local or global x, by x's type. `x.f.g` goes on to field g of that, & so on.
  `.f` gets it from the ref on the stack: `v ref.cast &str .s`. `=.f` sets it, `n v =.next` being `n v struct.set node next`.
  With x a `*line` these load & store field f of the layout
- `as *line` takes the i32 on the stack as the address of a `line`
- `as i32` makes a `*` on the stack a plain i32, with no layout. An i32 stays as it is
- `=x` sets local or global x, `:=x` tees local x
- `local x:i32 y:?node` declares locals, anywhere in a function. One of type `&T` has to be set before it's read, & what's set in a block isn't after it
- `let x` declares local x with the type of what's on the stack, & sets it to that: `v ref.cast &str let s`
  It lasts to the end of the block it's in, or its `else` or next `case`. After that, another `let` can have the name, or use its local if that's of the same type.
  The name section leaves out a local that has had more than one name
- `block:i32 $l`, `loop $l`, `if:i32:i32`, `block:NAME`: label & types are optional. NAME is a func type, for blocks with params
- `else cond then .. end` is else if: `then` is an if that takes up the rest of the else, & its `end` also ends the outer if
- `while $l cond do .. end` is a loop that runs while cond is true: `loop $l cond if .. br $l end end`. `$l` is optional, `br $l` in the body goes round again
- `for $l i bound.. do .. end` is `while i bound.. <s do .. i 1 + =i end`, i being a local or global i32.
  `$l` is optional, `br $l` goes back without adding 1. To go on to the next i, put a block in it: `for i n do block $l .. br $l .. end end`
- `switch $l value.. case A .. case B case C .. default .. end` is a `br_table` on the i32 value. Cases are
  constants, one after another share a body. Each body ends with a `br` out of the switch, unless it ends with
  `return`, `unreachable` or `br`. With no default, other values go past the `end`. `$l` is optional, the switch's
  end. Cases should be close together, as the table has an entry for each value from the least to the most
- `br_table $a,$b,$default`
- `throw TAG`, & `try_table:types.. $l catch TAG $c catch_all $c .. end`, also `catch_ref` & `catch_all_ref`.
  A catch's label counts from outside the try_table
- `ref.cast &T` / `ref.cast ?T`, same for `ref.test`, `br_on_cast $l ?eq &T`
- `select` also does for refs of one type. `select.t type` says which
- `call_indirect TABLE TYPE`. Ops on tables always name theirs: `table.get t`, `table.copy TO FROM`, `table.init TABLE ELEM`, `elem.drop ELEM`,
  `array.new_elem TYPE ELEM`
- `memory.size`, `memory.grow`, `memory.fill` & `memory.init DATA` take `mem=M`, & `memory.copy` takes `mem=TO,FROM`. `data.drop DATA`
- loads & stores take `offset=N` `align=N` `mem=M`. Atomics can't have another `align=` than their size. For a table at a fixed address, `i 2 << i32.load offset=(tab)`
- SIMD ops are all there, relaxed ones too. `v128.const i8x16 ..` takes a number for each lane, shapes being
  `i8x16 i16x8 i32x4 i64x2 f32x4 f64x2`. `i8x16.extract_lane_u 3`, `i8x16.shuffle` & 16 lanes,
  `v128.load8_lane offset=N 3`. No shorthand for these: `0 i8x16.splat` is 16 zero bytes
- `typeidx T` & `datalen D` push an i32 of a type's index & a data segment's length
- `strlit T "text"` makes an array T (of bytes, or wider) from a data segment holding the text.
  To name the text use a const: `const HI="hi"`, then `strlit bytes HI`

### Types

`wa` follows what's on the stack, so a wrong type is an error with its line: `+ wants i64, got i32`. In code after a `br`, `return` & the like there can be anything.

| | i32, i64 | f32, f64 | refs |
|---|---|---|---|
| `+ - *` | yes | yes | |
| `== !=` | yes | yes | `==` is `ref.eq`, `!=` that & `!` |
| `/s /u %s %u & \| ^ << >>s >>u <s <u >s >u <=s <=u >=s >=u` | yes | | |
| `/ < > <= >=` | | yes | |
| `!` | `eqz` | | `ref.is_null` |

- Both sides have to be of one type, also for shifts: `x n <<` with x an i64 wants n as one. Nothing is converted, as `i64.extend_i32_s` & `_u` differ
- The number in `x 1 +` or `1 x -` is an i64 when x is. That also goes for `=x`, args, results, & `br`, but not for a number that came out of a block, `select` or local.
  One over 0x7fffffff has to be written with `i64.const`
- An int is never made a float: `x 2.0 *`, not `x 2 *`. For an f32 it's `x f32.const 2 *`
- Names with a type in them, as `i64.add`, only take that

The module gets a name section with the names of all that has one, labels & locals too, so engine errors &
stack traces read in the source's names.
