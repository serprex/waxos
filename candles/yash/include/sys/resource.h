// yash only ends by the signal its last command ended by if it can turn off core dumps first. waxos has none
struct rlimit { int rlim_cur, rlim_max; };
enum { RLIMIT_CORE };
#define setrlimit(what, limit) 0
