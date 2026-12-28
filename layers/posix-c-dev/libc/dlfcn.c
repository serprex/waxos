// Nothing can be loaded into a program yet, so all of these fail & say why
#include <dlfcn.h>
#include <stddef.h>

static _Thread_local char *why;

void *dlopen(const char *p, int how) {
	(void)p, (void)how;
	why = "waxos can't load code into a program that runs";
	return NULL;
}
void *dlsym(void *restrict h, const char *restrict name) {
	(void)h, (void)name;
	why = "not a handle from dlopen";
	return NULL;
}
int dlclose(void *h) {
	dlsym(h, NULL);
	return -1;
}
int dladdr(const void *restrict p, Dl_info_t *restrict i) {
	(void)p, (void)i;
	why = "no loaded file has this address";
	return 0;
}
char *dlerror(void) {
	char *s = why;
	why = NULL;
	return s;
}
