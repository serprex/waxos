// There are no shared libraries, so none opens
#define RTLD_DEFAULT 0
#define RTLD_NOW 0
#define RTLD_LOCAL 0
#define dlopen(name, how) ((void)(name), (void *)0)
#define dlsym(lib, name) ((void)(lib), (void *)0)
#define dlclose(lib) ((void)(lib))
#define dlerror() "there are no shared libraries here"
