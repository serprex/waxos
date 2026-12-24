// configure puts this at the end of config.h: what Perl wants that isn't in libc
#ifndef WAXOS_H
#define WAXOS_H
#include <signal.h>
// A handler only runs when the program makes a call, so a loop with none has to ask. Perl checks for signals at each jump back & call of a sub.
// Every 256th time that asks waxos too
static unsigned char checks;
static inline int signals(void) {
	sigset_t none;
	if (!++checks) { sigemptyset(&none); sigprocmask(SIG_BLOCK, &none, NULL); }
	return 0;
}
#define PERL_ASYNC_CHECK() if (UNLIKELY((signals(), PL_sig_pending))) PL_signalhook(aTHX)
// POSIX has getaddrinfo in place of these, which hosts.c makes them of
struct hostent *gethostbyname(const char *), *gethostbyaddr(const void *, unsigned, int);
#define h_addr h_addr_list[0]
#endif
