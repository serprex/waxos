// Signals. The host keeps those we catch until they're asked for, so handlers run when a call that can wait ends,
// or one from here. A loop that makes no such calls sees its handler late.
// The host has each thread's mask, & picks a thread that doesn't hold a signal. So one that's held is never seen here.
// setjmp's side is in the compiler, see gen.c.
// L_SIGNALS is for all that threads share here. It's never held while a handler runs
#include "wax.h"
#include "event.h"
#include <limits.h>
#include <signal.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

enum { NSIG = NSIG_MAX };
#define BIT(s) (1ull << (s))
#define NEVER (BIT(SIGKILL) | BIT(SIGSTOP)) // can't be caught or held
typedef struct { int pid, code, status, over; } Why; // as the host gives it. status is sigqueue's value
static struct sigaction acts[NSIG];
static sigset_t known;              // those we asked the host about
static unsigned char told[NSIG];    // what the host does with each: op_signal's how in layers/os/os.wa
int __over[TIMERS];
unsigned char __timer[TIMERS];
union sigval __sigval[TIMERS];
static _Thread_local sigset_t mask; // what the host has too, once hasmask is set
static _Thread_local int hasmask;
static _Thread_local unsigned ran;  // counts the handlers that ran

static int bad(int s) {
	if (s > 0 && s < NSIG) return 0;
	errno = EINVAL;
	return 1;
}

// A new process has no timers
void __forked(void) { memset(__timer, 0, sizeof __timer); }
static int came(int e, int again);
// Has WAIT make a call again that something else than a handler ended
void __watch(void) { __came = came; }
static void tell(int s) {
	if (NEVER & BIT(s)) return;
	LOCK(L_SIGNALS);
	if (!(known & BIT(s))) {
		// a program can be started with some ignored. Asking changes it, so that's put back
		known |= BIT(s);
		told[s] = __wax_signal(s, 2);
		if (told[s] < 2) __wax_signal(s, told[s]);
		if (told[s] == 1) acts[s].sa_handler = SIG_IGN;
	}
	int how = acts[s].sa_handler == SIG_IGN ? 1 : acts[s].sa_handler == SIG_DFL ? 0 : s == SIGCHLD && acts[s].sa_flags & SA_NOCLDSTOP ? 3 : 2;
	if (how >= 2) __watch();
	if (s == SIGCHLD && (how == 1 || acts[s].sa_flags & SA_NOCLDWAIT)) how |= 4;
	if (how != told[s]) __wax_signal(s, told[s] = how);
	UNLOCK(L_SIGNALS);
}
static siginfo_t info(int s, const Why *w) {
	siginfo_t i = { .si_signo = s, .si_code = w->code, .si_pid = w->pid };
	if (w->code == SI_TIMER) {
		i.si_value = __sigval[w->status];
		__over[w->status] = w->over;
	} else if (w->code < 0) i.si_value.sival_int = w->status;
	else if (s == SIGCHLD) i.si_status = w->status;
	return i;
}

static void setmask(sigset_t m) {
	sigset_t was;
	if (m != mask) __wax_hold(mask = m, 0, &was);
}
static void getmask(void) {
	if (!hasmask) { hasmask = 1; __wax_hold(0, 3, &mask); }
}
// Handles s, which the host just gave us. Gives 0 when no handler ran, 1 when one did, & 2 when it isn't one to go on waiting after
static int deliver(int s) {
	Why w;
	__wax_sigfrom(s, &w.pid);
	LOCK(L_SIGNALS);
	struct sigaction a = acts[s];
	siginfo_t i = info(s, &w);
	int runs = a.sa_handler != SIG_IGN && a.sa_handler != SIG_DFL;
	if (runs && a.sa_flags & SA_RESETHAND) { acts[s].sa_handler = SIG_DFL; tell(s); }
	UNLOCK(L_SIGNALS);
	// another thread has just changed it. The host has the default, which may end or stop us
	if (a.sa_handler == SIG_DFL) __wax_kill(getpid(), s);
	if (!runs) return 0;
	ran++;
	getmask();
	sigset_t was = mask;
	setmask((was | a.sa_mask | (a.sa_flags & SA_NODEFER ? 0 : BIT(s))) & ~NEVER);
	ucontext_t u = { .uc_sigmask = was };
	if (a.sa_flags & SA_SIGINFO) a.sa_sigaction(s, &i, &u);
	else a.sa_handler(s);
	// check goes on with those that came meanwhile
	setmask(u.uc_sigmask & ~NEVER);
	return a.sa_flags & SA_RESTART ? 1 : 2;
}
static int check(void) {
	int r = 0;
	for (int s; (s = __wax_sigtake()); ) {
		int k = deliver(s);
		if (k > r) r = k;
	}
	return r;
}
// After a call that can wait gave e. Gives whether to make the call again: when no handler ran, or, with again,
// when they all have SA_RESTART
static int came(int e, int again) {
	int r = check();
	return e == EINTR && (!r || (again && r == 1));
}

int raise(int s) {
	if (bad(s)) return -1;
	__wax_thread_kill(0, s);
	check();
	return 0;
}
int kill(pid_t p, int s) {
	int e = __wax_kill(p, s);
	// one of them may be us
	check();
	return __ret(e);
}
int __queue(pid_t p, int s, int code, union sigval v) {
	int e = p > 0 ? __wax_sigqueue(p, s, code, v.sival_int) : ESRCH;
	check();
	return __ret(e);
}
int sigqueue(pid_t p, int s, union sigval v) { return __queue(p, s, SI_QUEUE, v); }
int sigaction(int s, const struct sigaction *restrict a, struct sigaction *restrict old) {
	if (bad(s)) return -1;
	if (a && NEVER & BIT(s)) { errno = EINVAL; return -1; }
	check();
	LOCK(L_SIGNALS);
	tell(s);
	struct sigaction t = acts[s];
	if (a) {
		acts[s] = *a;
		tell(s);
	}
	UNLOCK(L_SIGNALS);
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
int pthread_sigmask(int how, const sigset_t *restrict m, sigset_t *restrict old) {
	if (m && how != SIG_BLOCK && how != SIG_UNBLOCK && how != SIG_SETMASK) return EINVAL;
	getmask();
	sigset_t was = mask;
	if (m) {
		setmask((how == SIG_BLOCK ? was | *m : how == SIG_UNBLOCK ? was & ~*m : *m) & ~NEVER);
		// also if the mask is the same, as one that waits has to come before this returns
		check();
	}
	if (old) *old = was;
	return 0;
}
int sigprocmask(int how, const sigset_t *restrict m, sigset_t *restrict old) { return __ret(pthread_sigmask(how, m, old)); }
int sigpending(sigset_t *m) { check(); __wax_sigpending(m); return 0; }

int __sigmasked(const sigset_t *m, sigset_t *old) {
	unsigned was = ran;
	sigprocmask(SIG_SETMASK, m, old);
	return ran != was;
}
int sigsuspend(const sigset_t *m) {
	Sub s = { .id = CLOCK_MONOTONIC, .time = INT64_MAX, .abs = 1 };
	Event ev;
	sigset_t old;
	int n, e = 0;
	unsigned was = ran;
	sigprocmask(SIG_SETMASK, m, &old);
	while (ran == was && e != ECANCELED) POINT(e, 0, __wasi_poll_oneoff(&s, &ev, 1, &n));
	sigprocmask(SIG_SETMASK, &old, NULL);
	return __ret(e == ECANCELED ? e : EINTR);
}
int pause(void) {
	sigset_t m;
	sigprocmask(0, NULL, &m);
	return sigsuspend(&m);
}
int sigtimedwait(const sigset_t *restrict set, siginfo_t *restrict i, const struct timespec *restrict t) {
	long long until = 0;
	struct { int s; Why why; } r;
	int e;
	if (t) {
		if (t->tv_nsec < 0 || t->tv_nsec > 999999999) { errno = EINVAL; return -1; }
		until = __now(CLOCK_MONOTONIC) + (t->tv_sec > 4000000000 ? 4000000000 : t->tv_sec) * 1000000000 + t->tv_nsec;
	}
	POINT(e, 0, __wax_sigwait(*set, until, &r));
	if (e) return __ret(e);
	siginfo_t got = info(r.s, &r.why);
	if (i) *i = got;
	return r.s;
}
int sigwaitinfo(const sigset_t *restrict set, siginfo_t *restrict i) { return sigtimedwait(set, i, NULL); }
int sigwait(const sigset_t *restrict set, int *restrict s) {
	do *s = sigtimedwait(set, NULL, NULL); while (*s < 0);
	return 0;
}

static const char names[NSIG][8] = {
	"", "HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "BUS", "FPE", "KILL", "USR1", "SEGV", "USR2", "PIPE", "ALRM", "TERM",
	"", "CHLD", "CONT", "STOP", "TSTP", "TTIN", "TTOU", "URG", "XCPU", "XFSZ", "", "", "WINCH",
	[SIGRTMIN] = "RTMIN", "RTMIN+1", "RTMIN+2", "RTMIN+3", "RTMAX-3", "RTMAX-2", "RTMAX-1", "RTMAX"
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
	else if (strlen(b) == 7 && b[6] > '0' && b[6] < '7' && (!memcmp(b, "RTMIN+", 6) || !memcmp(b, "RTMAX-", 6))) v = b[5] == '+' ? SIGRTMIN + b[6] - '0' : SIGRTMAX - b[6] + '0';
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

_Thread_local int __sjid;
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
