// There's no dlopen, so MODULE LOAD gives an error
#include <stddef.h>
#define RTLD_NOW 2
#define RTLD_LOCAL 0
typedef struct { const char *dli_fname, *dli_sname; void *dli_fbase, *dli_saddr; } Dl_info;
static inline void *dlopen(const char *path, int how) { return NULL; }
static inline void *dlsym(void *lib, const char *name) { return NULL; }
static inline int dlclose(void *lib) { return -1; }
static inline char *dlerror(void) { return "waxos has no dlopen"; }
static inline int dladdr(const void *p, Dl_info *info) { return 0; }
