#ifndef _DLFCN_H
#define _DLFCN_H
#define RTLD_LAZY 1
#define RTLD_NOW 2
#define RTLD_GLOBAL 4
#define RTLD_LOCAL 0
typedef struct {
	const char *dli_fname;
	void *dli_fbase;
	const char *dli_sname;
	void *dli_saddr;
} Dl_info_t;
void *dlopen(const char *, int), *dlsym(void *restrict, const char *restrict);
int dlclose(void *), dladdr(const void *restrict, Dl_info_t *restrict);
char *dlerror(void);
#endif
