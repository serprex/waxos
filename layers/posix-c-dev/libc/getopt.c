#include <unistd.h>
#include <stdio.h>
#include <string.h>

char *optarg;
int optind = 1, opterr = 1, optopt;
static int at = 1;

int getopt(int argc, char *const *argv, const char *opts) {
	int quiet = *opts == ':';
	if (!optind) { optind = 1; at = 1; }
	char *a = optind < argc ? argv[optind] : NULL;
	if (!a || a[0] != '-' || !a[1]) return -1;
	if (!strcmp(a, "--")) { optind++; return -1; }
	int c = optopt = (unsigned char)a[at++];
	const char *o = c == ':' ? NULL : strchr(opts, c);
	optarg = NULL;
	if (o && o[1] == ':') {
		if (a[at]) optarg = a + at;
		else if (optind + 1 < argc) optarg = argv[++optind];
		optind++;
		at = 1;
		if (optarg) return c;
		if (opterr && !quiet) fprintf(stderr, "%s: option needs an argument: %c\n", argv[0], c);
		return quiet ? ':' : '?';
	}
	if (!a[at]) { optind++; at = 1; }
	if (o) return c;
	if (opterr && !quiet) fprintf(stderr, "%s: no such option: %c\n", argv[0], c);
	return '?';
}
