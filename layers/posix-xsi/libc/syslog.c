// syslog adds lines to /var/log/messages, as posix's logger does: 2026-01-31T12:00:00Z user.notice root[12]: text
// The file is opened for each message, so openlog & closelog have none to open or close
#include "../../posix-c-dev/libc/wax.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <time.h>
#include <unistd.h>
#include <sys/stat.h>

static const char *ident;
static int opts, facility = LOG_USER, mask = 0xff;

void openlog(const char *s, int o, int f) { ident = s; opts = o; facility = f; }
void closelog(void) { openlog(NULL, 0, LOG_USER); }
int setlogmask(int m) {
	int old = mask;
	if (m) mask = m;
	return old;
}
// The text, on one line. e is for %m, which printf doesn't have
static char *text(const char *f, va_list ap, int e) {
	char *s = NULL, *r = NULL;
	size_t n;
	FILE *o = open_memstream(&s, &n);
	if (!o) return NULL;
	for (; *f; f++) {
		if (*f == '%' && f[1] == 'm') { fputs(strerror(e), o); f++; continue; }
		fputc(*f, o);
		if (*f == '%' && f[1]) fputc(*++f, o);
	}
	if (fclose(o) || vasprintf(&r, s, ap) < 0) r = NULL;
	free(s);
	if (!r) return NULL;
	n = strlen(r);
	if (n && r[n - 1] == '\n') r[n - 1] = 0;
	if (!(o = open_memstream(&s, &n))) { free(r); return NULL; }
	for (char *p = r; *p; p++) if (*p == '\n') fputs("\\n", o); else fputc(*p, o);
	free(r);
	return fclose(o) ? free(s), NULL : s;
}
static int put(int fd, int pri, const char *s) {
	static const char levels[][8] = { "emerg", "alert", "crit", "err", "warning", "notice", "info", "debug" };
	static const char names[24][8] = { "kern", "user", "mail", "daemon", "auth", [6] = "lpr", "news", "uucp", "cron",
		[16] = "local0", "local1", "local2", "local3", "local4", "local5", "local6", "local7" };
	char at[32], id[16] = "";
	struct tm tm;
	time_t now = time(NULL);
	unsigned k = pri >> 3;
	if (fd < 0) return -1;
	strftime(at, sizeof at, "%Y-%m-%dT%H:%M:%SZ", gmtime_r(&now, &tm));
	if (opts & LOG_PID) snprintf(id, sizeof id, "[%d]", (int)getpid());
	int r = dprintf(fd, "%s %s.%s %s%s: %s\n", at, k < 24 && *names[k] ? names[k] : "user", levels[pri & 7], ident ? ident : "root", id, s);
	close(fd);
	return r;
}
void syslog(int pri, const char *f, ...) {
	int e = errno;
	if (!(mask & LOG_MASK(pri & 7))) return;
	if (!(pri & ~7)) pri |= facility;
	__nocancel++;
	va_list ap;
	va_start(ap, f);
	char *s = text(f, ap, e);
	va_end(ap);
	if (s) {
		mkdir("/var", 0755);
		mkdir("/var/log", 0755);
		if (put(open("/var/log/messages", O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644), pri, s) < 0 && opts & LOG_CONS)
			put(open("/dev/console", O_WRONLY | O_NOCTTY | O_CLOEXEC), pri, s);
		free(s);
	}
	__nocancel--;
	errno = e;
}
