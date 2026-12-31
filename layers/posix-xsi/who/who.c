// who [-abdHlmpqrstTu] [file], who am i: who's logged in, from the records <utmpx.h> has, or those in file.
// A line has the name, the terminal & the time
//   -T            after the name, whether write may send there: +, - or ?. See mesg
//   -u            after the time, how long it's been idle, which is always ? as nothing keeps it, & the process's pid
//   -m, am i      only for the terminal who is on, so nothing when it isn't on one
//   -q            only the names, & how many. Other options do nothing then
//   -b            when waxos started                     -H  a line of titles first
//   -d -l -p      processes that ended, terminals that wait for a login, others init started
//   -t            changes of the clock                   -r  init's level: it has none
//   -a            all of -b -d -l -p -r -t -T -u         -s  is what it does without options
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <utmpx.h>

#define TEXT(f) (int)sizeof(f), f	// for %.*s, as a full one has no 0 at the end
static int state, idle;

static void show(const struct utmpx *u) {
	int t = u->ut_type;
	char s = ' ', when[32];
	time_t at = u->ut_tv.tv_sec;
	if (t == BOOT_TIME) printf("reboot ");
	else if (t == OLD_TIME || t == NEW_TIME) printf("clock ");
	else if (t == LOGIN_PROCESS) printf("LOGIN ");
	else printf("%.*s ", TEXT(u->ut_user));
	if (t == USER_PROCESS || t == LOGIN_PROCESS) {
		char p[sizeof u->ut_line + 6];
		struct stat st;
		snprintf(p, sizeof p, "/dev/%.*s", TEXT(u->ut_line));
		s = stat(p, &st) ? '?' : st.st_mode & S_IWGRP ? '+' : '-';
	}
	if (state) printf("%c ", s);
	if (t == BOOT_TIME) printf("system boot ");
	else if (t == OLD_TIME || t == NEW_TIME) printf(t == OLD_TIME ? "old time " : "new time ");
	else printf("%.*s ", TEXT(u->ut_line));
	struct tm *m = localtime(&at);
	if (m && strftime(when, sizeof when, "%b %e %H:%M", m)) printf("%s", when); else putchar('?');
	if (idle && t >= USER_PROCESS) printf(" ? %d", (int)u->ut_pid);
	putchar('\n');
}
static int fail(const char *file, const char *why) {
	fflush(stdout);
	fprintf(stderr, "who: %s: %s\n", file, why);
	return 1;
}

int main(int argc, char **argv) {
	int o, types = 0, head = 0, here = 0, quick = 0, users = 0;	// types has a bit for each ut_type. EMPTY's is for -r, as none are shown
	const char *line = NULL, *file;
	FILE *f = NULL;
	while ((o = getopt(argc, argv, "abdHlmpqrstTu")) != -1) switch (o) {
		case 'a': types = 255; state = idle = 1; break;
		case 'b': types |= 1 << BOOT_TIME; break;
		case 'd': types |= 1 << DEAD_PROCESS; break;
		case 'H': head = 1; break;
		case 'l': types |= 1 << LOGIN_PROCESS; break;
		case 'm': here = 1; types |= 1 << USER_PROCESS; break;
		case 'p': types |= 1 << INIT_PROCESS; break;
		case 'q': quick = 1; break;
		case 'r': types |= 1 << EMPTY; break;
		case 's': types |= 1 << USER_PROCESS; break;
		case 't': types |= 1 << OLD_TIME | 1 << NEW_TIME; break;
		case 'T': state = 1; types |= 1 << USER_PROCESS; break;
		case 'u': idle = 1; types |= 1 << USER_PROCESS; break;
		default: fputs("usage: who [-abdHlmpqrstTu] [file]\n       who am i\n", stderr); return 2;
	}
	argv += optind, argc -= optind;
	if (argc == 2 && !strcmp(argv[0], "am") && (!strcmp(argv[1], "i") || !strcmp(argv[1], "I"))) {
		here = 1;
		types |= 1 << USER_PROCESS;
		argc = 0;
	}
	if (argc > 1) { fputs("who: only one file is taken\n", stderr); return 2; }
	file = argc ? argv[0] : NULL;
	if (file && !(f = fopen(file, "r"))) return fail(file, strerror(errno));
	if (quick) types = 1 << USER_PROCESS, here = 0;
	if (!types) types = 1 << USER_PROCESS;
	if (here) {
		for (int i = 0; i < 3 && !line; i++) line = ttyname(i);
		if (line && !strncmp(line, "/dev/", 5)) line += 5;
	}
	if (head && !quick) printf("NAME %sLINE TIME%s\n", state ? "S " : "", idle ? " IDLE PID" : "");
	for (;;) {
		struct utmpx u, *p = &u;
		if (f) {
			size_t n = fread(&u, 1, sizeof u, f);
			if (ferror(f)) return fail(file, strerror(errno));
			if (!n) break;
			if (n < sizeof u || u.ut_type < EMPTY || u.ut_type > DEAD_PROCESS) return fail(file, "not a list of users");
		} else if (!(p = getutxent())) break;
		if (p->ut_type == EMPTY || !(types >> p->ut_type & 1)) continue;
		if (here && (!line || strncmp(p->ut_line, line, sizeof p->ut_line))) continue;
		if (quick) printf("%s%.*s", users++ ? " " : "", TEXT(p->ut_user));
		else show(p);
	}
	if (quick) printf("%s# users=%d\n", users ? "\n" : "", users);
	if (fflush(stdout) || ferror(stdout)) return fail("stdout", strerror(errno));
	return 0;
}
