// fmtmsg: a message for the user, as LABEL: SEVERITY: TEXT & TO FIX: ACTION TAG
#include "../../posix-c-dev/libc/wax.h"
#include <fmtmsg.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { LABEL = 1, SEVERITY = 2, TEXT = 4, ACTION = 8, TAG = 16, ALL = 31 };

// The parts that MSGVERB picks
static int verb(void) {
	static const char words[][9] = { "label", "severity", "text", "action", "tag" };
	const char *s = getenv("MSGVERB");
	int r = 0, i;
	if (!s || !*s) return ALL;
	for (;; s++) {
		size_t n = strcspn(s, ":");
		for (i = 0; i < 5 && (strlen(words[i]) != n || strncmp(words[i], s, n)); i++);
		if (i == 5) return ALL;
		r |= 1 << i;
		s += n;
		if (!*s) return r;
	}
}
static int put(int fd, int on, const char *label, const char *sev, const char *text, const char *act, const char *tag) {
	if (!(on & LABEL)) label = NULL;
	if (!(on & SEVERITY)) sev = NULL;
	if (!(on & TEXT)) text = NULL;
	if (!(on & ACTION)) act = NULL;
	if (!(on & TAG)) tag = NULL;
	int one = label || sev || text, two = act || tag;
#define S(s) s ? s : ""
	return dprintf(fd, "%s%s%s%s%s%s%s%s%s%s%s", S(label), label && (sev || text) ? ": " : "", S(sev), sev && text ? ": " : "", S(text),
		one && two ? "\n" : "", act ? "TO FIX: " : "", S(act), act && tag ? " " : "", S(tag), one || two ? "\n" : "") < 0;
}
static int fmtmsg1(long class, const char *label, int sev, const char *text, const char *act, const char *tag) {
	static const char *const names[] = { NULL, "HALT", "ERROR", "WARNING", "INFO" };
	const char *colon = label ? strchr(label, ':') : NULL;
	int r = MM_OK;
	if (label && (!colon || colon - label > 10 || strlen(colon + 1) > 14)) return MM_NOTOK;
	if (sev < 0 || sev > 4) return MM_NOTOK;
	if (class & MM_PRINT && put(2, verb(), label, names[sev], text, act, tag)) r |= MM_NOMSG;
	if (class & MM_CONSOLE) {
		int fd = open("/dev/console", O_WRONLY | O_CLOEXEC);
		if (fd < 0 || put(fd, ALL, label, names[sev], text, act, tag)) r |= MM_NOCON;
		if (fd >= 0) close(fd);
	}
	return r == (MM_NOMSG | MM_NOCON) ? MM_NOTOK : r;
}
int fmtmsg(long class, const char *label, int sev, const char *text, const char *act, const char *tag) { WHOLE(int, fmtmsg1(class, label, sev, text, act, tag)); }
