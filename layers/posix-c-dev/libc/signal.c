// Signals. A program can send any, but only those it sends itself run its handlers: one from another does what it
// does by default, whatever signal() said, as nothing here looks for them yet.
// setjmp's side is in the compiler, see gen.c
#include "wax.h"
#include <signal.h>
#include <setjmp.h>
#include <stdlib.h>
#include <unistd.h>

enum { NSIG = 32 };
static struct sigaction acts[NSIG];
static sigset_t mask, pending;

static int bad(int s) {
	if (s > 0 && s < NSIG) return 0;
	errno = EINVAL;
	return 1;
}

static void deliver(int s) {
	struct sigaction a = acts[s];
	if (a.sa_handler == SIG_IGN) return;
	if (a.sa_handler == SIG_DFL) {
		if (s == SIGCHLD || s == SIGCONT || s == SIGURG || (s >= SIGSTOP && s <= SIGTTOU)) return;
		_Exit(128 + s);
	}
	if (a.sa_flags & SA_RESETHAND) acts[s].sa_handler = SIG_DFL;
	sigset_t was = mask;
	mask |= a.sa_mask;
	if (!(a.sa_flags & SA_NODEFER)) mask |= 1ull << s;
	if (a.sa_flags & SA_SIGINFO) {
		siginfo_t i = { .si_signo = s, .si_pid = getpid() };
		a.sa_sigaction(s, &i, NULL);
	} else a.sa_handler(s);
	mask = was;
}
static void check(void) {
	for (int s = 1; s < NSIG; s++)
		if (pending & ~mask & 1ull << s) { pending &= ~(1ull << s); deliver(s); }
}
int raise(int s) {
	if (bad(s)) return -1;
	pending |= 1ull << s;
	check();
	return 0;
}
int kill(pid_t p, int s) {
	if (s < 0 || s >= NSIG) { errno = EINVAL; return -1; }
	if (p == getpid() || p == 0) return s ? raise(s) : 0;
	int e = __wax_kill(p, s);
	if (e) { errno = e; return -1; }
	return 0;
}
int sigaction(int s, const struct sigaction *restrict a, struct sigaction *restrict old) {
	if (bad(s)) return -1;
	if (a && (s == SIGKILL || s == SIGSTOP)) { errno = EINVAL; return -1; }
	struct sigaction t = acts[s];
	if (a) acts[s] = *a;
	if (old) *old = t;
	return 0;
}
void (*signal(int s, void (*f)(int)))(int) {
	struct sigaction a = { .sa_handler = f, .sa_flags = SA_RESTART }, old;
	return sigaction(s, &a, &old) ? SIG_ERR : old.sa_handler;
}
int sigemptyset(sigset_t *m) { *m = 0; return 0; }
int sigfillset(sigset_t *m) { *m = -1ull; return 0; }
int sigaddset(sigset_t *m, int s) { if (bad(s)) return -1; *m |= 1ull << s; return 0; }
int sigdelset(sigset_t *m, int s) { if (bad(s)) return -1; *m &= ~(1ull << s); return 0; }
int sigismember(const sigset_t *m, int s) { return bad(s) ? -1 : (int)(*m >> s & 1); }
int sigprocmask(int how, const sigset_t *restrict m, sigset_t *restrict old) {
	if (old) *old = mask;
	if (!m) return 0;
	if (how == SIG_BLOCK) mask |= *m;
	else if (how == SIG_UNBLOCK) mask &= ~*m;
	else if (how == SIG_SETMASK) mask = *m;
	else { errno = EINVAL; return -1; }
	check();
	return 0;
}
int sigpending(sigset_t *m) { *m = pending; return 0; }

int __sjid;
_Noreturn void longjmp(jmp_buf e, int v) {
	e[2] = v ? v : 1;
	__asm__(void, "throw 0", e);
}
_Noreturn void siglongjmp(sigjmp_buf e, int v) { longjmp(e, v); }
