// Functions made while a program runs. waxos has only wasm, so what makes them can be used wherever waxos is.
//   wasm_buf b = {0};
//   wasm_uint(&b, 0);                             no locals
//   wasm_op(&b, 0x20); wasm_uint(&b, 0);          local.get 0
//   wasm_op(&b, 0x41); wasm_int(&b, 7);           i32.const 7
//   wasm_op(&b, 0x6a); wasm_op(&b, 0x0b);         i32.add, end
//   int (*add7)(int) = (int (*)(int))wasm_func("i>i", &b);
#ifndef _WASM_H
#define _WASM_H
#include <stddef.h>
typedef struct { unsigned char *p; size_t n, __cap; int __full; } wasm_buf;
void wasm_put(wasm_buf *, const void *, size_t);
void wasm_op(wasm_buf *, int);                  // an instruction. The second byte or number of 0xfc0a & the like is its low byte
void wasm_uint(wasm_buf *, unsigned long long); // for numbers of locals, types, labels, & the align & offset of a load
void wasm_int(wasm_buf *, long long);           // for i32.const & i64.const
void wasm_f32(wasm_buf *, float), wasm_f64(wasm_buf *, double);
void wasm_free(wasm_buf *);                     // empties it. It can be used again
// Gives a function whose code is in the buffer as wasm has it: its locals, instructions & an end. NULL if it can't, & wasm_error says why.
// types is words with a space between, as "ii>i d>d >": params, > & the result, of i for int & pointers, l for long long, f float, d double.
// A struct or _Complex with no more than two of those in all, arrays included, is each of them, as param or result. A union is what its largest
// member is, the first if there are more, unless that has gaps other members may use. Other structs & unions are an address: of a copy for a
// param, & for a result it's the first param & there's none after >.
// The first is the function's own. call_indirect has the others by number, from 0 for its own, to call what C has the address of.
// Memory, the table & global 0, the stack pointer, are the program's.
// It's there till the program ends. There's room for about 4000, which all programs share, so the same code & types give the same function again.
// All threads can call it
void *wasm_func(const char *types, const wasm_buf *);
// Whether f is a function of these types: "ii>i". 0 if it has others, is NULL, or is no function at all, & also when there's no room to find out.
// A call with other types ends the program. This takes the place of one function for each list of types
int wasm_is(const char *types, const void *f);
const char *wasm_error(void);
#endif
