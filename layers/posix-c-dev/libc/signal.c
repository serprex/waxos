// Signals. The host keeps those we catch until they're asked for, so handlers run when a call that can wait ends,
// or one from here. A loop that makes no such calls sees its handler late.
// The host has the mask too, for programs we start, but we catch those that are held, so they can be waited for.
// setjmp's side is in the compiler, see gen.c
#include "wax.h"
#include <signal.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

enum { NSIG = 32 };
#define BIT(s) (1ull << (s))
#define NEVER (BIT(SIGKILL) | BIT(SIGSTOP)) // can't be caught or held
static struct sigaction acts[NSIG];
static sigset_t mask, pending;
typedef struct { int pid, code, status, over; } Why; // as waxos.sigfrom gives it
static Why why[NSIG];
static unsigned known;              // those we asked the host about
static unsigned char told[NSIG];    // what the host does with each: op_signal's how in os/os.wa
int __over[TIMERS];
unsigned char __timer[TIMERS];
union sigval __sigval[TIMERS];
static unsigned ran;                // counts the handlers that ran

static int bad(int s) {
	if (s > 0 && s < NSIG) return 0;
	errno = EINVAL;
	return 1;
}

// Gets those the host kept
static void pull(void) {
	for (int s; (s = __wax_sigtake()); ) {
		Why y, *w = &why[s];
		__wax_sigfrom(s, &y.pid);
		if (!(pending & BIT(s))) *w = y;
		else if (y.code == SI_TIMER && w->code == SI_TIMER && w->status == y.status) w->over += y.over + 1;
		pending |= BIT(s);
	}
}
// A new process has no signals waiting & no timers
void __forked(void) {
	pending = 0;
	memset(__timer, 0, sizeof __timer);
}
// s is no longer pending, but handled
static void take(int s) {
	pending &= ~BIT(s);
	if (why[s].code == SI_TIMER) __over[why[s].status] = why[s].over;
}
static int came(int e, int again);
static void begin(void);
static void tell(int s) {
	begin();
	if (NEVER & BIT(s)) return;
	if (!(known & 1u << s)) {
		// a program can be started with some ignored. Asking changes it, so that's put back
		known |= 1u << s;
		told[s] = __wax_signal(s, 2);
		if (told[s] < 2) __wax_signal(s, told[s]);
		if (told[s] == 1) acts[s].sa_handler = SIG_IGN;
	}
	int how = acts[s].sa_handler == SIG_IGN ? 1 : acts[s].sa_handler != SIG_DFL || mask & BIT(s) ? 2 : 0;
	if (how == 2) __came = came;
	if (how == 2 && s == SIGCHLD && acts[s].sa_flags & SA_NOCLDSTOP) how = 3;
	if (how != told[s]) __wax_signal(s, told[s] = how);
}

// Takes over those that were held when we started
static void begin(void) {
	static int begun;
	if (begun) return;
	begun = 1;
	unsigned m = mask = (unsigned)__wax_hold(-1, 0);
	for (int s = 1; s < NSIG; s++) if (m >> s & 1) tell(s);
	__wax_hold(m, 0);
}
static siginfo_t info(int s) {
	siginfo_t i = { .si_signo = s, .si_code = why[s].code, .si_pid = why[s].pid };
	if (i.si_code == SI_TIMER) i.si_value = __sigval[why[s].status];
	else if (s == SIGCHLD) i.si_status = why[s].status;
	return i;
}

// Gives 0 when no handler ran, 1 when one did, & 2 when it isn't one to go on waiting after
static int deliver(int s) {
	struct sigaction a = acts[s];
	if (a.sa_handler == SIG_IGN) return 0;
	if (a.sa_handler == SIG_DFL) {
		// the host has the default, which may end or stop us
		__wax_kill(getpid(), s);
		return 0;
	}
	if (a.sa_flags & SA_RESETHAND) { acts[s].sa_handler = SIG_DFL; tell(s); }
	sigset_t was = mask;
	sigset_t held = a.sa_mask | (a.sa_flags & SA_NODEFER ? 0 : BIT(s));
	sigprocmask(SIG_BLOCK, &held, NULL);
	ran++;
	if (a.sa_flags & SA_SIGINFO) {
		siginfo_t i = info(s);
		a.sa_sigaction(s, &i, NULL);
	} else a.sa_handler(s);
	sigprocmask(SIG_SETMASK, &was, NULL);
	return a.sa_flags & SA_RESTART ? 1 : 2;
}
static int check(void) {
	int r = 0;
	begin();
	pull();
	for (int s = 1; s < NSIG; s++) {
		if (!(pending & ~mask & BIT(s))) continue;
		take(s);
		int k = deliver(s);
		if (k > r) r = k;
	}
	return r;
}
// After a call that can wait gave e. Gives whether to make the call again: when no handler ran, or, with again,
// when they all have SA_RESTART
static int came(int e, int again) {
	int r = check();
	for (int s = 1; again < 0 && s < NSIG; s++) if (pending & BIT(s)) { pending &= ~BIT(s); __wax_kill(getpid(), s); }
	return e == EINTR && (!r || (again && r == 1));
}

int raise(int s) {
	if (bad(s)) return -1;
	tell(s);
	if (!(pending & BIT(s))) why[s] = (Why){ getpid() };
	pending |= BIT(s);
	check();
	return 0;
}
int kill(pid_t p, int s) {
	if (s < 0 || s >= NSIG) { errno = EINVAL; return -1; }
	if (p == getpid()) return s ? raise(s) : 0;
	int e = __wax_kill(p, s);
	// one of them may be us
	check();
	return __ret(e);
}
int sigaction(int s, const struct sigaction *restrict a, struct sigaction *restrict old) {
	if (bad(s)) return -1;
	if (a && NEVER & BIT(s)) { errno = EINVAL; return -1; }
	check();
	tell(s);
	struct sigaction t = acts[s];
	if (a) {
		acts[s] = *a;
		if (a->sa_handler == SIG_IGN) pending &= ~BIT(s);
		tell(s);
	}
	if (old) *old = t;
	return 0;
}
void (*signal(int s, void (*f)(int)))(int) {
	struct sigaction a = { .sa_handler = f, .sa_flags = SA_RESTART }, old;
	return sigaction(s, &a, &old) ? SIG_ERR : old.sa_handler;
}
int sigemptyset(sigset_t *m) { *m = 0; return 0; }
int sigfillset(sigset_t *m) { *m = -1ull; return 0; }
int sigaddset(sigset_t *m, int s) { if (bad(s)) return -1; *m |= BIT(s); return 0; }
int sigdelset(sigset_t *m, int s) { if (bad(s)) return -1; *m &= ~BIT(s); return 0; }
int sigismember(const sigset_t *m, int s) { return bad(s) ? -1 : (int)(*m >> s & 1); }
int sigprocmask(int how, const sigset_t *restrict m, sigset_t *restrict old) {
	begin();
	sigset_t was = mask, new = mask;
	if (m) {
		if (how == SIG_BLOCK) new |= *m;
		else if (how == SIG_UNBLOCK) new &= ~*m;
		else if (how == SIG_SETMASK) new = *m;
		else { errno = EINVAL; return -1; }
		// before the host is told to do the default with those it kept
		pull();
		mask = new & ~NEVER;
		for (int s = 1; s < NSIG; s++) if ((was ^ mask) & BIT(s)) tell(s);
		if (was != mask) __wax_hold((unsigned)mask, 0);
		check();
	}
	if (old) *old = was;
	return 0;
}
int sigpending(sigset_t *m) { check(); *m = pending; return 0; }

// Waits until that time, or for a signal
static void nap(long long until) {
	Sub s = { .id = CLOCK_MONOTONIC, .time = until, .abs = 1 };
	Event ev;
	int n;
	__wasi_poll_oneoff(&s, &ev, 1, &n);
}
int __sigmasked(const sigset_t *m, sigset_t *old) {
	unsigned was = ran;
	sigprocmask(SIG_SETMASK, m, old);
	return ran != was;
}
int sigsuspend(const sigset_t *m) {
	sigset_t old;
	unsigned was = ran;
	sigprocmask(SIG_SETMASK, m, &old);
	while (ran == was) { nap(INT64_MAX); check(); }
	sigprocmask(SIG_SETMASK, &old, NULL);
	errno = EINTR;
	return -1;
}
int pause(void) { return sigsuspend(&mask); }
int sigtimedwait(const sigset_t *restrict set, siginfo_t *restrict i, const struct timespec *restrict t) {
	long long until = INT64_MAX;
	if (t) {
		if (t->tv_nsec < 0 || t->tv_nsec > 999999999) { errno = EINVAL; return -1; }
		long long now = __now(CLOCK_MONOTONIC);
		if (t->tv_sec < 9000000000 - now / 1000000000) until = now + t->tv_sec * 1000000000 + t->tv_nsec;
	}
	for (;;) {
		pull();
		for (int s = 1; s < NSIG; s++) {
			if (!(pending & *set & BIT(s))) continue;
			take(s);
			if (i) *i = info(s);
			return s;
		}
		unsigned was = ran;
		check();
		if (ran != was) { errno = EINTR; return -1; }
		if (t && __now(CLOCK_MONOTONIC) >= until) { errno = EAGAIN; return -1; }
		nap(until);
	}
}
int sigwaitinfo(const sigset_t *restrict set, siginfo_t *restrict i) { return sigtimedwait(set, i, NULL); }
int sigwait(const sigset_t *restrict set, int *restrict s) {
	do *s = sigtimedwait(set, NULL, NULL); while (*s < 0);
	return 0;
}

static const char names[NSIG][8] = {
	"", "HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "BUS", "FPE", "KILL", "USR1", "SEGV", "USR2", "PIPE", "ALRM", "TERM",
	"", "CHLD", "CONT", "STOP", "TSTP", "TTIN", "TTOU", "URG", "", "", "", "", "WINCH"
};
int sig2str(int s, char *b) {
	if (s <= 0 || s >= NSIG || !*names[s]) return -1;
	strcpy(b, names[s]);
	return 0;
}
int str2sig(const char *restrict b, int *restrict n) {
	char *e;
	long v = *b >= '0' && *b <= '9' ? strtol(b, &e, 10) : 0;
	if (v) { if (*e) return -1; }
	else while (++v < NSIG && strcmp(names[v], b)) ;
	if (v <= 0 || v >= NSIG || !*names[v]) return -1;
	*n = v;
	return 0;
}
void psignal(int s, const char *m) {
	int e = errno, has = m && *m;
	fprintf(stderr, "%s%s%s\n", has ? m : "", has ? ": " : "", strsignal(s));
	errno = e;
}
void psiginfo(const siginfo_t *i, const char *m) { psignal(i->si_signo, m); }

int __sjid;
_Noreturn void longjmp(jmp_buf e, int v) {
	e[2] = v ? v : 1;
	__asm__(void, "throw 0", e);
}
// The mask goes after what setjmp keeps
int *__sigsave(sigjmp_buf e, int m) {
	e[4] = m != 0;
	if (m) sigprocmask(0, NULL, (sigset_t *)(e + 6));
	return e;
}
_Noreturn void siglongjmp(sigjmp_buf e, int v) {
	if (e[4]) sigprocmask(SIG_SETMASK, (sigset_t *)(e + 6), NULL);
	longjmp(e, v);
}
