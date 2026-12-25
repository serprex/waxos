// ipcrm [-q msgid|-Q msgkey|-s semid|-S semkey|-m shmid|-M shmkey] ..: removes message queues, semaphores & shared memory
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/msg.h>
#include <sys/sem.h>
#include <sys/shm.h>
#include <unistd.h>

int main(int argc, char **argv) {
	int o, st = 0;
	while ((o = getopt(argc, argv, "q:Q:s:S:m:M:")) != -1) {
		int key = o == 'Q' || o == 'S' || o == 'M', id;
		char *end;
		if (o == '?') { fputs("usage: ipcrm [-q msgid|-Q msgkey|-s semid|-S semkey|-m shmid|-M shmkey] ..\n", stderr); return 2; }
		errno = 0;
		long long v = strtoll(optarg, &end, 0);
		if (!*optarg || *end || errno || v < INT_MIN || v > UINT_MAX) {
			fprintf(stderr, "ipcrm: %s isn't a number\n", optarg);
			st = 1;
			continue;
		}
		int msg = o == 'q' || o == 'Q', sem = o == 's' || o == 'S';
		// one with no key can't be named by it
		id = !key ? (int)v : !v ? -1 : msg ? msgget(v, 0) : sem ? semget(v, 0, 0) : shmget(v, 0, 0);
		if (id != -1 && !(msg ? msgctl(id, IPC_RMID, NULL) : sem ? semctl(id, 0, IPC_RMID) : shmctl(id, IPC_RMID, NULL))) continue;
		const char *what = msg ? "message queue" : sem ? "semaphore" : "shared memory";
		fprintf(stderr, "ipcrm: there's no %s with %s %s\n", what, key ? "key" : "id", optarg);
		st = 1;
	}
	if (optind < argc) { fputs("ipcrm: no operands are taken\n", stderr); return 2; }
	return st;
}
