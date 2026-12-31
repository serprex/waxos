# <aio.h>
cat >t.c <<'X'
#include <aio.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static int n, last, code;
static void h(int s, siginfo_t *i, void *x) { n++; last = i->si_value.sival_int; code = i->si_code; }
static _Atomic int called;
static void call(union sigval v) { called = v.sival_int; }
static int wait1(struct aiocb *c) {
	const struct aiocb *l[] = { NULL, c };
	while (aio_suspend(l, 2, NULL)) if (errno != EINTR) return -1;
	return aio_error(c);
}
static struct aiocb on(int fd, void *b, size_t n, off_t at) { return (struct aiocb){ .aio_fildes = fd, .aio_buf = b, .aio_nbytes = n, .aio_offset = at }; }
int main(void) {
	char b[64] = "", d[AIO_MAX + 1][4];
	alarm(20);
	int st, p[2], q[2], fd = open("f", O_RDWR | O_CREAT | O_TRUNC, 0600);
	struct aiocb c = on(fd, "hello world", 11, 0), e, m[AIO_MAX + 1], *l[AIO_MAX + 1];
	const struct aiocb *one[] = { &e };
	struct timespec ms = { 0, 20000000 };
	T(!aio_write(&c) && !wait1(&c) && aio_return(&c) == 11);
	T(!lseek(fd, 0, SEEK_CUR));
	c = on(fd, b, 5, 6);
	T(!aio_read(&c) && !wait1(&c) && aio_return(&c) == 5 && !strcmp(b, "world"));
	c = on(fd, b, 5, 100);
	T(!aio_read(&c) && !wait1(&c) && aio_return(&c) == 0);
	c = on(fd, NULL, 0, 0);
	T(!aio_fsync(O_SYNC, &c) && !wait1(&c) && !aio_return(&c) && aio_fsync(77, &c) == -1 && errno == EINVAL);
	c = on(99, b, 1, 0);
	T(aio_read(&c) == -1 && errno == EBADF && aio_error(&c) == EBADF && aio_cancel(99, NULL) == -1 && errno == EBADF);
	c = on(fd, b, 1, -1);
	T(aio_read(&c) == -1 && errno == EINVAL);

	// a pipe with nothing in it holds up neither its other end nor files, & can't be cancelled, but what's behind it can
	pipe(p);
	e = on(p[0], b, 4, 0);
	T(!aio_read(&e));
	T(aio_suspend(one, 1, &ms) == -1 && errno == EAGAIN && aio_error(&e) == EINPROGRESS);
	// it can be cancelled till its thread begins it, which takes a while on a busy computer
	while (aio_cancel(p[0], &e) == AIO_CANCELED) {
		T(!aio_read(&e));
		nanosleep(&ms, NULL);
	}
	c = on(p[0], d, 4, 0);
	T(!aio_read(&c) && aio_cancel(p[0], &c) == AIO_CANCELED && aio_error(&c) == ECANCELED && aio_return(&c) == -1);
	T(aio_cancel(p[0], NULL) == AIO_NOTCANCELED && aio_cancel(fd, NULL) == AIO_ALLDONE);
	c = on(fd, d, 4, 0);
	T(!aio_read(&c) && !wait1(&c) && aio_error(&e) == EINPROGRESS);
	// fork's child has none of it, & can ask for its own
	pid_t kid = fork();
	if (!kid) {
		T(aio_cancel(p[0], NULL) == AIO_ALLDONE);
		c = on(fd, b, 5, 0);
		T(!aio_read(&c) && !wait1(&c) && !memcmp(b, "hello", 5));
		return bad;
	}
	T(waitpid(kid, &st, 0) == kid && !st);
	c = on(p[1], "late", 4, 0);
	T(!aio_write(&c) && !wait1(&e) && aio_return(&e) == 4 && !memcmp(b, "late", 4) && !wait1(&c));

	// how it tells: a signal with a value, or a call
	struct sigaction a = { .sa_sigaction = h, .sa_flags = SA_SIGINFO };
	sigaction(SIGRTMIN, &a, NULL);
	c = on(fd, b, 5, 0);
	c.aio_sigevent = (struct sigevent){ .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGRTMIN, .sigev_value.sival_int = 42 };
	T(!aio_read(&c) && !wait1(&c));
	while (!n) nanosleep(&ms, NULL);
	T(n == 1 && last == 42 && code == SI_ASYNCIO);
	c.aio_sigevent = (struct sigevent){ .sigev_notify = SIGEV_THREAD, .sigev_notify_function = call, .sigev_value.sival_int = 43 };
	T(!aio_read(&c));
	while (!called) nanosleep(&ms, NULL);
	T(called == 43 && !aio_error(&c));
	c.aio_sigevent.sigev_notify = 9;
	T(aio_read(&c) == -1 && errno == EINVAL);

	// to the end, in order
	int ap = open("g", O_RDWR | O_CREAT | O_TRUNC | O_APPEND, 0600);
	for (int i = 0; i < 26; i++) {
		snprintf(d[i], sizeof d[i], "%c", 'a' + i);
		m[i] = on(ap, d[i], 1, 0);
		m[i].aio_lio_opcode = i == 3 ? LIO_NOP : LIO_WRITE;
		l[i] = i == 5 ? NULL : &m[i];
	}
	T(!lio_listio(LIO_WAIT, l, 26, NULL) && pread(ap, b, 64, 0) == 24 && !memcmp(b, "abceghijklmnopqrstuvwxyz", 24));
	n = 0;
	struct sigevent all = { .sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGRTMIN, .sigev_value.sival_int = 44 };
	T(!lio_listio(LIO_NOWAIT, l, 26, &all));
	while (!n) nanosleep(&ms, NULL);
	T(n == 1 && last == 44 && lseek(ap, 0, SEEK_END) == 48 && !aio_error(&m[25]));
	m[1].aio_fildes = 99;
	T(lio_listio(LIO_WAIT, l, 26, NULL) == -1 && errno == EIO && aio_error(&m[1]) == EBADF && !aio_error(&m[2]));
	T(lio_listio(7, l, 1, NULL) == -1 && errno == EINVAL && lio_listio(LIO_WAIT, l, AIO_LISTIO_MAX + 1, NULL) == -1 && errno == EINVAL);

	// no more than AIO_MAX
	pipe(q);
	for (int i = 0; i <= AIO_MAX; i++) {
		m[i] = on(q[0], d[i], 1, 0);
		T(aio_read(&m[i]) == (i < AIO_MAX ? 0 : -1));
	}
	T(errno == EAGAIN && aio_error(&m[AIO_MAX]) == EAGAIN);
	write(q[1], "xy", 2);
	T(!wait1(&m[1]) && d[0][0] == 'x' && d[1][0] == 'y');
	// it may have begun the next one, or not
	st = aio_cancel(q[0], NULL);
	T(st == AIO_CANCELED || st == AIO_NOTCANCELED);
	T(aio_error(&m[2]) == (st == AIO_NOTCANCELED ? EINPROGRESS : ECANCELED));
	for (int i = 3; i < AIO_MAX; i++) T(aio_error(&m[i]) == ECANCELED);
	// a write to what can't be written fails, & it's no trouble that one hasn't ended
	c = on(q[0], b, 1, 0);
	T(aio_write(&c) == -1 && errno == EBADF && sysconf(_SC_AIO_MAX) == AIO_MAX);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
