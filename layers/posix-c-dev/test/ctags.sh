mkdir ct
cat >ct/a.c <<'X'
#include <stdio.h>
/* int no(void) { */
#define MAX(a, b) \
	((a) > (b) ? (a) : (b))
#define PLAIN 1
typedef struct Node { int x; struct Node *next; } Node, *NodeP;
typedef int (*Func)(int a, int b);
typedef unsigned long word;
typedef int row[3];
enum color { RED, GREEN };
struct later;
int proto(int a);
static int table[] = { MAX(1, 2), 3 };
char *s = "int bad(void) {";
int one(int a) { typedef int inner; return a; }
static struct Node *
two(void)
{
#if PLAIN
	if (s[0] == '{') {
#else
	if (s[0] == '}') {
#endif
		return 0;
	}
	return 0; // a/b \ c
}
int old(a, b) int a; char *b; { return a; }
int (*pick(int n))(int) { return one; }
int main(void) { return one(1) / 2; }
MAKES(x)
int after(void) { return 0; }
int takes(struct Node *n) { return n->x; }
X
filt='cut -d " " -f 1,2'
ok 0 'Func 7\nMAX 3\nMa 30\nNode 6\nNodeP 6\nafter 32\ncolor 10\nold 28\none 15\npick 29\nrow 9\ntakes 33\ntwo 17\nword 8\n' ctags -x ct/a.c
filt=
printf 'int f(void) { return 1/2; } // \\\nint g(void) {}\n#define F(x) x\n' >b.h
ok 0 'F 3 b.h #define F(x) x\nf 1 b.h int f(void) { return 1/2; } // \\\n' ctags -x b.h
ok 0 '' ctags b.h
ok 0 'F\tb.h\t/^#define F(x) x$/\nf\tb.h\t/^int f(void) { return 1\\/2; } \\/\\/ \\\\$/\n' cat tags
printf 'int e(void) {}\n' >c.c
ok 0 '' ctags -a c.c b.h
ok 0 'F\ne\nf\n' cut -f 1 tags
ok 0 '' ctags -f t2 c.c
ok 0 'e\tc.c\t/^int e(void) {}$/\n' cat t2
bad 1 '' ctags nosuch.c
bad 2 '' ctags
