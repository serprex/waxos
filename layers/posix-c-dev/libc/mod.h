// What wasm.c & dlfcn.c share
#include <wasm.h>
int __table_more(int n), __table_export(int h, const char *name, int n), __table_share(int from); // in table.wa
extern Lock __table_lock; // for who adds to the table: all threads have to see the same there
extern char __memory_shared[];
#define SHARED ((int)__memory_shared)
static _Import("waxos", "drop") void __wax_drop(int);
// adds what's in b as section id, & empties b. Adds text as a name
void __wasm_section(wasm_buf *o, int id, wasm_buf *b);
void __wasm_name(wasm_buf *b, const char *s, int n);
void __wasm_mem(wasm_buf *b); // the import of env.memory
// an instance of the module in m, whose imports from "rt" are rt's exports. Or less than 0, with why in the text of 200 at e
int __wasm_new(const wasm_buf *m, int rt, int base, int tbase, char *e);
