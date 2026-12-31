// wasm.h: puts code in a module of its own, whose one func goes in the program's table
#include "wax.h"
#include "mod.h"
#include <stdlib.h>
#include <string.h>

WAX(module_new)(const void *, int);
WAX(module_error)(int, char *, int);
WAX(instantiate)(int, int, int, int);

static _Thread_local char why[200];

void wasm_put(wasm_buf *b, const void *p, size_t n) {
	if (b->__full || !n) return;
	if (n > b->__cap - b->n) {
		size_t c = b->__cap ? b->__cap : 64;
		while (c < b->n + n && c < 1u << 30) c *= 2;
		unsigned char *q = c < b->n + n ? NULL : realloc(b->p, c);
		if (!q) { b->__full = 1; return; }
		b->p = q;
		b->__cap = c;
	}
	memcpy(b->p + b->n, p, n);
	b->n += n;
}
static void put1(wasm_buf *b, int c) { unsigned char u = c; wasm_put(b, &u, 1); }
void wasm_op(wasm_buf *b, int c) {
	if (c > 255) { put1(b, c >> 8); wasm_uint(b, c & 255); }
	else put1(b, c);
}
void wasm_uint(wasm_buf *b, unsigned long long v) {
	for (; v > 127; v >>= 7) put1(b, (v & 127) | 128);
	put1(b, v);
}
void wasm_int(wasm_buf *b, long long v) {
	for (; v > 63 || v < -64; v >>= 7) put1(b, (v & 127) | 128);
	put1(b, v & 127);
}
void wasm_f32(wasm_buf *b, float f) { wasm_put(b, &f, 4); }
void wasm_f64(wasm_buf *b, double f) { wasm_put(b, &f, 8); }
void wasm_free(wasm_buf *b) {
	free(b->p);
	*b = (wasm_buf){0};
}

void __wasm_section(wasm_buf *o, int id, wasm_buf *b) {
	put1(o, id);
	wasm_uint(o, b->n);
	wasm_put(o, b->p, b->n);
	o->__full |= b->__full;
	b->n = 0;
}
void __wasm_name(wasm_buf *b, const char *s, int n) {
	wasm_uint(b, n);
	wasm_put(b, s, n);
}
void __wasm_mem(wasm_buf *b) {
	wasm_put(b, "\3env\6memory\2", 12);
	if (SHARED) wasm_put(b, "\3\0\x80\x80\4", 5);
	else wasm_put(b, "\0", 2);
}
int __wasm_new(const wasm_buf *m, int rt, int base, int tbase, char *e) {
	if (m->__full) { strcpy(e, "out of memory"); return -1; }
	int h = __wax_module_new(m->p, m->n), i = h;
	if (h >= 0) {
		i = __wax_instantiate(h, rt, base, tbase);
		__wax_drop(h);
	}
	if (i < 0) {
		int n = __wax_module_error(i, e, 199);
		e[n < 199 ? n : 199] = 0;
		__wax_drop(-i);
	}
	return i;
}

// Those that were made
typedef struct Made { struct Made *next; void *f; const char *types; size_t n; unsigned char code[]; } Made;
static Made *made;
Lock __table_lock;

static int valtype(int c) { return c == 'i' ? 0x7f : c == 'l' ? 0x7e : c == 'f' ? 0x7d : c == 'd' ? 0x7c : 0; }

static void *make(const char *types, const wasm_buf *code) {
	wasm_buf m = {0}, b = {0}, t = {0};
	int ntypes = 0, i = -1;
	for (const char *s = types; ; s++) {
		const char *e = s;
		while (valtype(*e)) e++;
		const char *r = e + (*e == '>'), *z = r;
		while (valtype(*z)) z++;
		if (*e != '>' || (*z && *z != ' ')) { strcpy(why, "types is wrong"); goto end; }
		put1(&t, 0x60);
		wasm_uint(&t, e - s);
		for (; s < e; s++) put1(&t, valtype(*s));
		wasm_uint(&t, z - r);
		for (; r < z; r++) put1(&t, valtype(*r));
		ntypes++;
		if (!*(s = z)) break;
	}
	wasm_put(&m, "\0asm\1\0\0\0", 8);
	wasm_uint(&b, ntypes);
	wasm_put(&b, t.p, t.n);
	b.__full |= t.__full;
	__wasm_section(&m, 1, &b);
	put1(&b, 3);
	__wasm_mem(&b);
	wasm_put(&b, "\3env\x19__indirect_function_table\1\x70\0", 34);
	wasm_put(&b, "\3env\x0f__stack_pointer\3\x7f\1", 23);
	__wasm_section(&m, 2, &b);
	wasm_put(&b, "\1", 2);
	__wasm_section(&m, 3, &b);
	wasm_put(&b, "\1\1f\0", 5);
	__wasm_section(&m, 7, &b);
	put1(&b, 1);
	wasm_uint(&b, code->n);
	wasm_put(&b, code->p, code->n);
	b.__full |= code->__full;
	__wasm_section(&m, 10, &b);
	i = __wasm_new(&m, 0, 0, 0, why);
	if (i >= 0) {
		int h = i;
		if ((i = __table_export(h, "f", 1)) < 0) strcpy(why, "no room");
		__wax_drop(h);
	}
end:
	wasm_free(&m);
	wasm_free(&b);
	wasm_free(&t);
	return i < 0 ? NULL : (void *)i;
}

void *wasm_func(const char *types, const wasm_buf *b) {
	void *f = NULL;
	TAKE(&__table_lock);
	for (Made *m = made; m && !f; m = m->next)
		if (m->n == b->n && !memcmp(m->code, b->p, b->n) && !strcmp(m->types, types)) f = m->f;
	if (!f && (f = make(types, b))) {
		// if there's no room to remember it, it's only made again
		size_t n = strlen(types) + 1;
		Made *m = malloc(sizeof *m + b->n + n);
		if (m) {
			*m = (Made){ made, f, (char *)m->code + b->n, b->n };
			memcpy(m->code, b->p, b->n);
			memcpy(m->code + b->n, types, n);
			made = m;
		}
	}
	GIVE(&__table_lock);
	return f;
}
const char *wasm_error(void) { return why; }
int wasm_is(const char *types, const void *f) {
	static const unsigned char code[] = {
		0,
		0x20, 0, 0xfc, 16, 0, 0x4f,           // local.get 0, table.size, i32.ge_u
		0x04, 0x40, 0x41, 0, 0x0f, 0x0b,      // if i32.const 0, return, end
		0x20, 0, 0x25, 0, 0xfb, 0x14, 1, 0x0b // local.get 0, table.get, ref.test 1, end
	};
	char all[strlen(types) + 5];
	strcpy(all, "i>i ");
	strcat(all, types);
	wasm_buf b = {0};
	wasm_put(&b, code, sizeof code);
	int (*is)(const void *) = (int (*)(const void *))wasm_func(all, &b);
	wasm_free(&b);
	return is && is(f);
}
