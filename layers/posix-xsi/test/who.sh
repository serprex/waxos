# who, & <utmpx.h>, whose records it shows. They're in one test as there's only one list, & tests run at the same time
rm -f /dev/shm/utmpx
# the time as date has it
filt="sed 's/[A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]/TIME/; s/ [0-9]*\$/ PID/'"
ok 0 'root tty TIME\n' who
ok 0 'root tty TIME\n' who -s
ok 0 'root tty TIME ? PID\n' who -u
ok 0 'NAME LINE TIME\nroot tty TIME\n' who -H
ok 0 'reboot system boot TIME\n' who -b
ok 0 '' who -r
ok 0 '' who -dlpt
ok 0 'root\n# users=1\n' who -qb
filt="sed 's/[A-Z][a-z][a-z] [ 0-9][0-9] [0-9][0-9]:[0-9][0-9]/TIME/; s/ [0-9]*\$/ PID/; s/ [-+?] tty/ S tty/'"
ok 0 'root S tty TIME\n' who -T
ok 0 'NAME S LINE TIME IDLE PID\nreboot   system boot TIME\nroot S tty TIME ? PID\n' who -aH
filt=
# waxos started today, or yesterday if it's just past midnight
ok 0 '' sh -c 'd=$(who -b | cut -c 20-25); [ "$d" = "$(date "+%b %e")" ] || [ "$(date +%H)" = 00 ]'
bad 1 '' who nofile
bad 1 '' who .
bad 2 '' who a b c
bad 2 '' who -Z
cat >t.c <<'E'
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <utmpx.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s, errno %d\n", __LINE__, #e, errno); bad = 1; } while (0)
static int count(void) { int n = 0; setutxent(); while (getutxent()) n++; setutxent(); return n; }
int main(int argc, char **argv) {
	struct utmpx *p, u = { .ut_type = BOOT_TIME };
	// another process sees what was written
	if (argc > 1) return !(count() == 4 && (strcpy(u.ut_line, "pts/1"), p = getutxline(&u)) && !strcmp(p->ut_user, "you"));
	time_t now = time(NULL);
	T((p = getutxent()) && p->ut_type == BOOT_TIME && p->ut_tv.tv_sec <= now && p->ut_tv.tv_sec > now - 3600);
	T((p = getutxent()) && p->ut_type == USER_PROCESS && !strcmp(p->ut_user, "root") && !strcmp(p->ut_line, "tty") && p->ut_pid > 0 && p->ut_tv.tv_sec <= now && p->ut_tv.tv_sec > now - 3600);
	T(!getutxent() && !getutxent() && !getutxid(&u));
	setutxent();
	T((p = getutxid(&u)) && p->ut_type == BOOT_TIME && !getutxid(&u));
	setutxent();
	u.ut_type = OLD_TIME;
	T(!getutxid(&u));

	// a new one goes at the end, after those two
	u = (struct utmpx){ "me", "p1", "pts/1", getpid(), LOGIN_PROCESS, { now, 5 } };
	T((p = pututxline(&u)) && p != &u && !strcmp(p->ut_user, "me") && !getutxent() && count() == 3);
	T((p = getutxline(&u)) && p->ut_type == LOGIN_PROCESS && p->ut_pid == getpid() && p->ut_tv.tv_sec == now && p->ut_tv.tv_usec == 5 && !getutxline(&u));
	// the same id takes its place, whichever of the four types it is, & also when that's what getutxid gave
	setutxent();
	u.ut_type = INIT_PROCESS;
	T((p = getutxid(&u)) && !strcmp(p->ut_user, "me"));
	p->ut_type = USER_PROCESS;
	strcpy(p->ut_user, "you");
	T(pututxline(p) == p && !strcmp(p->ut_user, "you") && count() == 3);
	T((p = getutxid(&u)) && p->ut_type == USER_PROCESS && !strcmp(p->ut_user, "you"));
	// fields can be full, with no 0 at the end
	memset(&u, 'x', sizeof u);
	u.ut_type = USER_PROCESS;
	T(pututxline(&u) && count() == 4 && (p = getutxline(&u)) && !memcmp(p->ut_user, u.ut_user, sizeof u.ut_user));
	T(!system("./t again"));
	// nobody is on a line once its process ended
	strncpy(u.ut_line, "pts/2", sizeof u.ut_line);
	u.ut_type = DEAD_PROCESS;
	T(pututxline(&u) && count() == 4 && !getutxline(&u));
	u.ut_type = EMPTY;
	T(!pututxline(&u) && errno == EINVAL && !getutxid(&u));

	// many at once: none is lost
	for (int i = 0; i < 8; i++) if (!fork()) {
		u = (struct utmpx){ .ut_type = USER_PROCESS, .ut_id = { 'k', '0' + i } };
		for (int k = 0; k < 20; k++) if (!pututxline(&u)) _exit(1);
		_exit(0);
	}
	for (int i = 0, s; i < 8; i++) T(wait(&s) > 0 && !s);
	T(count() == 12);
	endutxent();
	puts(bad ? "bad" : "all right");
	return bad;
}
E
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o t t.c
ok 0 'all right\n' ./t
# what t wrote is there for who too
ok 0 'yes\n' sh -c 'who | grep -q "^you pts/1 " && echo yes'
rm -f /dev/shm/utmpx

# records of all types in a file
cat >w.c <<'X'
#include <stdio.h>
#include <string.h>
#include <utmpx.h>
int main(void) {
	struct utmpx u[] = {
		{ .ut_type = BOOT_TIME, .ut_tv = { 86400 } },
		{ .ut_type = EMPTY, .ut_user = "no" },
		{ .ut_type = OLD_TIME, .ut_tv = { 90000 } },
		{ .ut_type = NEW_TIME, .ut_tv = { 90060 } },
		{ "ann", "1", "none1", 11, USER_PROCESS, { 100000 } },
		{ "", "2", "none2", 12, LOGIN_PROCESS, { 100000 } },
		{ "cron", "3", "", 13, INIT_PROCESS, { 100000 } },
		{ "bob", "4", "none4", 14, DEAD_PROCESS, { 100000 } },
		{ "", "5", "null", 15, USER_PROCESS, { 1000000 } },
	};
	memset(u[8].ut_user, 'x', sizeof u[8].ut_user);
	return fwrite(u, sizeof u, 1, stdout) != 1;
}
X
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o w w.c
./w >list
x=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
export TZ=UTC0
ok 0 "ann none1 Jan  2 03:46\n$x null Jan 12 13:46\n" who list
ok 0 'reboot system boot Jan  2 00:00\n' who -b list
ok 0 'clock old time Jan  2 01:00\nclock new time Jan  2 01:01\n' who -t list
ok 0 'LOGIN none2 Jan  2 03:46\n' who -l list
ok 0 'cron  Jan  2 03:46\n' who -p list
ok 0 'bob none4 Jan  2 03:46\n' who -d list
ok 0 '' who -r list
ok 0 '' who -m list
ok 0 "ann $x\n# users=2\n" who -qbu list
ok 0 'ann ? none1 Jan  2 03:46 ? 11\n' sh -c 'who -Tu list | head -n 1'
ok 0 '9\n' sh -c 'who -aH list | grep -c .'
: >none
ok 0 '' who none
ok 0 '# users=0\n' who -q none
echo text >none
bad 1 '' who none
