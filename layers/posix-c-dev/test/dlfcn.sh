# dlopen can't load anything yet, & has to say so
cat >t.c <<'X'
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static int said(void) {
	char *s = dlerror();
	return s && *s && !strchr(s, '\n') && !dlerror();
}
int main(void) {
	Dl_info_t i;
	T(!dlerror());
	T(!dlopen("./x.o", RTLD_NOW | RTLD_LOCAL) && said());
	T(!dlopen(NULL, RTLD_LAZY | RTLD_GLOBAL) && said());
	T(!dlsym(NULL, "main") && said() && dlclose(NULL) && said() && !dladdr(&bad, &i) && said());
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c -l dl
ok 0 'all right\n' ./t
