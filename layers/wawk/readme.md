wawk is an awk written in `.wa`, [a macro assembly language for wasm](../../boot/readme.md#the-assembly-language).
It parses an awk program, compiles it to a wasm module, & runs that.

Objects are [WasmGC](https://github.com/WebAssembly/gc) structs & arrays. Memory only has the bytes given to & got from system calls, & regexes with the text they're tried on.

```
wa user/wawk.wa wawk                  # build it
wawk --ast 'NR > 1 { print $1 }'       # show the program's tree
wawk --dump f.wasm 'NR > 1'            # keep the module it's compiled to
layers/posix/test/run.sh awk           # test/parse & test/run, with the posix layer's tests
node bench/setup.js                    # fetch other awks' tests & benches to target/awk
node bench/suite.js                    # run the tests of onetrue-awk, gawk & GoAWK
node bench/bench.js                    # time bench/*.awk & what setup.js got, in wawk & gawk
```

`@include "file"` on a line of its own reads that file too, as in gawk, once each. But the path is from the dir of the file that has
the line, not from `AWKPATH`. On the command line it's from the current dir.

Strings are bytes: `length` counts those, & `.` in a regex is one byte.

## Layout

- `user/wawk.wa` includes the rest, & has the command line
- `lib/base.wa` types, token & node constants, macros
- `lib/sys.wa` system calls, & how memory is used
- `lib/io.wa` output buffer & syntax errors
- `lib/lex.wa` lexer
- `lib/parse.wa` recursive descent parser
- `lib/dump.wa` prints the tree
- `lib/num.wa` numbers & escapes in text, shared by the lexer & the runtime
- `lib/val.wa` awk values & operations on them
- `lib/run.wa` records, fields, special variables, print, the input loop
- `lib/fmt.wa` printf & sprintf, & numbers to text by CONVFMT & OFMT, with exact decimal digits
- `lib/str.wa` string builtins that don't need regexes
- `lib/arr.wa` awk arrays, a hash table
- `lib/re.wa` the builtins that use regexes. The matcher is `base/re.wa`, which grep, sed & libc use too
- `lib/file.wa` files & commands for getline & print, close, fflush, system, ENVIRON
- `lib/comp.wa` compiles the tree to a wasm module
