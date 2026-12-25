#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "waxos.h"
#undef pthread_create
int git_thread(pthread_t *t, void *(*f)(void *), void *x) {
	pthread_attr_t a;
	pthread_attr_init(&a);
	pthread_attr_setstacksize(&a, 1 << 20);
	int e = pthread_create(t, &a, f, x);
	pthread_attr_destroy(&a);
	return e;
}
int setitimer(int which, const struct itimerval *new, struct itimerval *old) {
	static timer_t t;
	static int made;
	if (!made && timer_create(CLOCK_MONOTONIC, NULL, &t)) return -1;
	made = 1;
	struct itimerspec s = { { new->it_interval.tv_sec, new->it_interval.tv_usec * 1000 }, { new->it_value.tv_sec, new->it_value.tv_usec * 1000 } };
	return timer_settime(t, 0, &s, NULL);
}
const char *git_found(const char *name) {
	static char path[PATH_MAX];
	const char *p = getenv("PATH");
	if (strchr(name, '/')) return name;
	while (p && *p) {
		int n = strcspn(p, ":");
		if (snprintf(path, sizeof path, "%.*s/%s", n ? n : 1, n ? p : ".", name) < (int)sizeof path && !access(path, X_OK)) return path;
		p += n + (p[n] == ':');
	}
	return "/bin/git";
}
