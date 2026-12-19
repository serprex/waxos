// poll & select, with WASI's poll_oneoff
#include "wax.h"
#include <poll.h>
#include <stdlib.h>
#include <sys/select.h>

enum { IN = POLLIN | POLLRDNORM, OUT = POLLOUT | POLLWRNORM };

// Waits for ns, or with no end if it's less than 0. An fd with no events asked for only says if it's closed
static int wait1(struct pollfd *p, nfds_t n, long long ns) {
	if (n > 65536) { errno = EINVAL; return -1; }
	Sub *s = malloc((n * 2 + 1) * sizeof *s);
	Event *e = malloc((n * 2 + 1) * sizeof *e);
	// which ways each fd can't go: 1 to read, 2 to write
	char *no = calloc(n + 1, 1);
	int got = 0, k, ready, late = 0, err = 0;
	long long now = __now(CLOCK_MONOTONIC), until = ns > 0x7fffffffffffffff - now ? 0x7fffffffffffffff : now + ns;
	if (!s || !e || !no) err = ENOMEM;
	while (!err && !got && !late) {
		k = 0;
		for (nfds_t i = 0; i < n; i++) {
			p[i].revents = 0;
			if (p[i].fd < 0) continue;
			int h = __fd(p[i].fd);
			if (h < 0) { p[i].revents = POLLNVAL; got++; continue; }
			if (p[i].events & IN && !(no[i] & 1)) s[k++] = (Sub){ .data = i, .type = 1, .id = h };
			if (p[i].events & OUT && !(no[i] & 2)) s[k++] = (Sub){ .data = i, .type = 2, .id = h };
		}
		if (got) s[k++] = (Sub){ .id = CLOCK_MONOTONIC };
		else if (ns >= 0) s[k++] = (Sub){ .id = CLOCK_MONOTONIC, .time = until, .abs = 1 };
		// it can't wait for nothing, so wait long, again & again
		else if (!k) s[k++] = (Sub){ .id = CLOCK_MONOTONIC, .time = 1ll << 50 };
		err = __wasi_poll_oneoff(s, e, k, &ready);
		for (int j = 0; !err && j < ready; j++) {
			struct pollfd *f = p + e[j].data;
			if (!e[j].type) { late = ns >= 0; continue; }
			// the fd is open, so it's only for the other way
			if (e[j].err == EBADF) { no[e[j].data] |= e[j].type; continue; }
			if (!f->revents) got++;
			// what's left can still be read when the other end is gone
			if (e[j].type == 1) f->revents |= (f->events & IN) | (e[j].gone & 1 ? POLLHUP : 0);
			else f->revents |= e[j].gone & 1 ? POLLERR : f->events & OUT;
		}
	}
	free(s);
	free(e);
	free(no);
	return err ? __ret(err) : got;
}
int poll(struct pollfd *p, nfds_t n, int ms) { return wait1(p, n, ms < 0 ? -1 : ms * 1000000ll); }

// t in ns, -1 for none, & -2 if it isn't valid
static long long span(const struct timespec *t) {
	if (!t) return -1;
	if (t->tv_sec < 0 || t->tv_nsec < 0 || t->tv_nsec > 999999999) return -2;
	return t->tv_sec > 9000000000 ? 9000000000000000000 : t->tv_sec * 1000000000 + t->tv_nsec;
}
// Sets the signal mask. Those that were held until now are delivered, & then there's no wait
static int masked(const sigset_t *m, sigset_t *old) {
	sigset_t held;
	sigpending(&held);
	sigprocmask(SIG_SETMASK, m, old);
	return m && held & ~*m;
}
int ppoll(struct pollfd *p, nfds_t n, const struct timespec *restrict t, const sigset_t *restrict m) {
	long long ns = span(t);
	sigset_t old;
	if (ns == -2) { errno = EINVAL; return -1; }
	int r = masked(m, &old) ? __ret(EINTR) : wait1(p, n, ns);
	sigprocmask(SIG_SETMASK, &old, NULL);
	return r;
}

static int select1(int n, fd_set *r, fd_set *w, fd_set *x, long long ns) {
	if (n < 0 || n > FD_SETSIZE || ns == -2) { errno = EINVAL; return -1; }
	struct pollfd *p = malloc((n + 1) * sizeof *p);
	int k = 0, got = -1;
	if (!p) return -1;
	for (int i = 0; i < n; i++) {
		int ev = (r && FD_ISSET(i, r) ? POLLIN : 0) | (w && FD_ISSET(i, w) ? POLLOUT : 0);
		if (ev || (x && FD_ISSET(i, x))) p[k++] = (struct pollfd){ i, ev };
	}
	if (wait1(p, k, ns) >= 0) {
		got = 0;
		for (int i = 0; i < k; i++) if (p[i].revents & POLLNVAL) got = -1;
		if (got) errno = EBADF;
	}
	if (!got) {
		if (r) FD_ZERO(r);
		if (w) FD_ZERO(w);
		// nothing here has exceptions
		if (x) FD_ZERO(x);
		for (int i = 0; i < k; i++) {
			if (p[i].revents & (POLLIN | POLLHUP)) { FD_SET(p[i].fd, r); got++; }
			if (p[i].revents & (POLLOUT | POLLERR)) { FD_SET(p[i].fd, w); got++; }
		}
	}
	free(p);
	return got;
}
int select(int n, fd_set *restrict r, fd_set *restrict w, fd_set *restrict x, struct timeval *restrict t) {
	struct timespec s;
	if (t) {
		if (t->tv_usec < 0 || t->tv_usec > 999999) { errno = EINVAL; return -1; }
		s = (struct timespec){ t->tv_sec, t->tv_usec * 1000 };
	}
	return select1(n, r, w, x, span(t ? &s : NULL));
}
int pselect(int n, fd_set *restrict r, fd_set *restrict w, fd_set *restrict x, const struct timespec *restrict t, const sigset_t *restrict m) {
	sigset_t old;
	int k = masked(m, &old) ? __ret(EINTR) : select1(n, r, w, x, span(t));
	sigprocmask(SIG_SETMASK, &old, NULL);
	return k;
}
