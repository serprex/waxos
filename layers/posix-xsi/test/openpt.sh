# ptys: a shell's session on one, & what the master & the session's leader get at the end
cat >p.c <<'X'
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>
#include <sys/wait.h>

static int bad;
#define T(x) ((x) ? 0 : (bad = 1, printf("line %d: %s, errno %d\n", __LINE__, #x, errno)))
static volatile sig_atomic_t hups;
static void hup(int s) { hups += s == SIGHUP; }

int main(void) {
	char b[200], name[32], c;
	int m, s, k, st, go[2];
	struct winsize w = { 5, 60 };
	struct termios t;
	alarm(20);
	T(posix_openpt(O_RDONLY) == -1 && errno == EINVAL);
	T((m = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC)) > 2 && fcntl(m, F_GETFD) == FD_CLOEXEC && !isatty(m));
	T(!grantpt(m) && !unlockpt(m) && !ptsname_r(m, name, sizeof name) && !strcmp(name, ptsname(m)));
	T(ptsname_r(m, b, 4) == ERANGE && !ptsname(99) && errno == EBADF);
	T((s = open("/dev/null", O_RDWR)) > 0 && !ptsname(s) && grantpt(s) == -1);
	close(s);
	T((s = open(name, O_RDWR | O_NOCTTY)) > 0 && isatty(s) && !strcmp(ttyname(s), name) && !ptsname(s));
	T(tcgetpgrp(s) == -1 && errno == ENOTTY && tcgetsid(s) == -1 && errno == ENOTTY);
	T(!tcsetwinsize(m, &w) && !tcgetwinsize(s, &w) && w.ws_row == 5 && w.ws_col == 60);
	T(!tcgetattr(s, &t));
	t.c_lflag &= ~ECHO;
	T(!tcsetattr(s, TCSANOW, &t) && write(m, "typed\n", 6) == 6 && read(s, b, 200) == 6 && !memcmp(b, "typed\n", 6));
	T(write(s, "shown", 5) == 5 && read(m, b, 200) == 5 && !memcmp(b, "shown", 5));
	close(s);
	T(!pipe(go));
	if (!(k = fork())) {
		close(m), close(go[0]);
		signal(SIGHUP, hup);
		T(setsid() == getpid() && open("/dev/tty", O_RDWR) == -1 && errno == ENXIO);
		T((s = open(name, O_RDWR)) > 0 && tcgetsid(s) == getpid() && tcgetpgrp(s) == getpid());
		T((st = open("/dev/tty", O_RDWR)) > 0 && !strcmp(ttyname(st), name));
		T(write(go[1], "x", 1) == 1);
		while (!hups) pause();
		T(!read(s, b, 1) && write(s, "x", 1) == -1 && errno == EIO);
		fflush(stdout);
		_exit(bad ? 1 : 7);
	}
	close(go[1]);
	T(read(go[0], &c, 1) == 1);
	close(m);
	T(waitpid(k, &st, 0) == k && WIFEXITED(st) && WEXITSTATUS(st) == 7);
	// all is read before the end
	T((m = posix_openpt(O_RDWR)) > 0);
	if (!(k = fork())) {
		s = open(ptsname(m), O_RDWR);
		_exit(write(s, "bye", 3) != 3);
	}
	T(waitpid(k, &st, 0) == k && !st && read(m, b, 200) == 3 && !read(m, b, 200));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o p p.c
ok 0 'all right\n' ./p </dev/null
