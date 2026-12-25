// What cutils.h has gcc's own functions for. x isn't 0
static inline int __builtin_clz(unsigned x) { int n = 0; for (; !(x >> 31); x <<= 1) n++; return n; }
static inline int __builtin_clzll(unsigned long long x) { return x >> 32 ? __builtin_clz(x >> 32) : 32 + __builtin_clz(x); }
static inline int __builtin_ctz(unsigned x) { int n = 0; for (; !(x & 1); x >>= 1) n++; return n; }
static inline int __builtin_ctzll(unsigned long long x) { return (unsigned)x ? __builtin_ctz(x) : 32 + __builtin_ctz(x >> 32); }
typedef void (*sighandler_t)(int);
#define alloca(n) __builtin_alloca(n)
// there's one thread
typedef int js_once_t;
#define JS_ONCE_INIT 0
#define js_once(once, f) (*(once) ? (void)0 : (*(once) = 1, f()))
// Not in POSIX. os.exec has it for its option groups, which fails here
#define setgroups(n, list) (errno = ENOSYS, -1)
