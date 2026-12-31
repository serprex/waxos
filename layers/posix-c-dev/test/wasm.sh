# <wasm.h>: functions made while the program runs
cat >t.c <<'X'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wasm.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static int seen;
static int saw(int x) { seen = x; return x + 1; }
static wasm_buf b;
static void get(int n) { wasm_op(&b, 0x20); wasm_uint(&b, n); }
static void num(int n) { wasm_op(&b, 0x41); wasm_int(&b, n); }

int main(void) {
	wasm_uint(&b, 0);
	get(0); num(-700); wasm_op(&b, 0x6a); wasm_op(&b, 0x0b);
	int (*less)(int) = (int (*)(int))wasm_func("i>i", &b);
	T(less && less(1000) == 300 && wasm_func("i>i", &b) == (void *)less);
	// calls C, & has one of each type
	b.n = 0;
	wasm_uint(&b, 0);
	get(0); num((int)saw);
	wasm_op(&b, 0x11); wasm_uint(&b, 1); wasm_uint(&b, 0);
	wasm_op(&b, 0xb7);                  // f64.convert_i32_s
	get(1); wasm_op(&b, 0xb9);          // f64.convert_i64_s
	wasm_op(&b, 0xa0);
	get(2); wasm_op(&b, 0xbb); wasm_op(&b, 0xa0);
	get(3); wasm_op(&b, 0xa0);
	wasm_op(&b, 0x44); wasm_f64(&b, 0.5); wasm_op(&b, 0xa0);
	wasm_op(&b, 0x0b);
	double (*sum)(int, long long, float, double) = (double (*)(int, long long, float, double))wasm_func("ilfd>d i>i", &b);
	T(sum && sum(1, 10, 100, 1000) == 1112.5 && seen == 1);
	// a string is cleared with memory.fill
	b.n = 0;
	wasm_uint(&b, 0);
	get(0); num('x'); get(1); wasm_op(&b, 0xfc0b); wasm_uint(&b, 0); wasm_op(&b, 0x0b);
	void (*fill)(char *, int) = (void (*)(char *, int))wasm_func("ii>", &b);
	char s[] = "hello";
	T(fill && (fill(s, 3), !strcmp(s, "xxxlo")));
	// a struct as result: swaps its two
	struct pair { int a; double b[1]; };
	wasm_free(&b);
	wasm_uint(&b, 0);
	wasm_op(&b, 0x20); wasm_uint(&b, 1);
	wasm_op(&b, 0x20); wasm_uint(&b, 0);
	wasm_op(&b, 0x0b);
	struct pair (*pair)(double, int) = (struct pair (*)(double, int))wasm_func("di>id >", &b);
	T(pair && pair(2.5, 7).a == 7 && pair(2.5, 7).b[0] == 2.5 && wasm_is("di>id", (void *)pair) && !wasm_is("di>i", (void *)pair));
	wasm_free(&b);
	T(!wasm_func("i>i", &b) && *wasm_error() && !wasm_func("i", &b) && !wasm_func("i>q", &b) && !wasm_func("", &b));
	wasm_free(&b);
	T(!b.n && !b.p);
	T(wasm_is("i>i", (void *)less) && wasm_is("i>i", (void *)saw) && wasm_is("ilfd>d", (void *)sum) && wasm_is("ii>", (void *)fill) && wasm_is("i>", (void *)free));
	T(!wasm_is("i>", (void *)less) && !wasm_is("ii>i", (void *)saw) && !wasm_is("l>i", (void *)less) && !wasm_is("i>i", (void *)free));
	T(!wasm_is("i>i", NULL) && !wasm_is("i>i", s) && !wasm_is("i>i", (void *)-1) && !wasm_is("i>q", (void *)less) && !wasm_is("", (void *)less));
	for (int i = 0; i < 500; i++) {
		wasm_uint(&b, 0);
		num(i); wasm_op(&b, 0x0b);
		int (*f)(void) = (int (*)(void))wasm_func(">i", &b);
		if (!f || f() != i) { T(!"500"); break; }
		wasm_free(&b);
	}
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
