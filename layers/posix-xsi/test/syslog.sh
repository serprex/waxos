# syslog & its kin, in the log that logger writes. Others may add to it too, so these look for their own tag
t=t$$.$PPID.$(date +%s)
cat >t.c <<'X'
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <syslog.h>
int main(int n, char **v) {
	char tag[99];
	int bad = 0;
	snprintf(tag, sizeof tag, "%s.a", v[1]);
	openlog(tag, LOG_NDELAY, LOG_DAEMON);
	syslog(LOG_ERR, "%s %d%% %%m\n", "one", 5);
	errno = ENOENT;
	syslog(LOG_INFO | LOG_LOCAL7, "%2$s: %m: %1$s", "b", "a");
	bad |= errno != ENOENT;
	syslog(LOG_MAIL | LOG_EMERG, "two\nlines\n");
	bad |= setlogmask(LOG_UPTO(LOG_WARNING)) != LOG_UPTO(LOG_DEBUG) || setlogmask(0) != LOG_UPTO(LOG_WARNING);
	syslog(LOG_NOTICE, "not this");
	syslog(LOG_WARNING, "but this");
	bad |= setlogmask(LOG_MASK(LOG_DEBUG)) != LOG_UPTO(LOG_WARNING);
	syslog(LOG_WARNING, "nor this");
	closelog();
	snprintf(tag, sizeof tag, "%s.b", v[1]);
	openlog(tag, LOG_PID | LOG_CONS | LOG_ODELAY | LOG_NOWAIT, LOG_USER);
	syslog(LOG_DEBUG, "%s", "%m");
	if (bad) puts("bad");
	return bad;
}
X
ok 0 '' c17 -D _XOPEN_SOURCE=800 -o t t.c
ok 0 '' ./t $t
sed -n "s/^20[0-9][0-9]-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-6][0-9]Z \([^ ]* \)$t/\1/p" /var/log/messages | sed 's/\[[0-9][0-9]*\]/[N]/' >got
ok 0 "daemon.err .a: one 5%% %%m\nlocal7.info .a: a: No such file or directory: b\nmail.emerg .a: two\\\\nlines\ndaemon.warning .a: but this\nuser.debug .b[N]: %%m\n" cat got
