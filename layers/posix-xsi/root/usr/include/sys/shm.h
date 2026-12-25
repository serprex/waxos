#ifndef _SYS_SHM_H
#define _SYS_SHM_H
#include <sys/ipc.h>
#include <stdint.h>
#define SHM_RDONLY 010000
#define SHM_RND 020000
#define SHMLBA 65536
#define SHM_FAILED ((void *)(intptr_t)-1)
typedef unsigned shmatt_t;
struct shmid_ds {
	struct ipc_perm shm_perm;
	size_t shm_segsz;
	pid_t shm_lpid, shm_cpid;
	shmatt_t shm_nattch;
	time_t shm_atime, shm_dtime, shm_ctime;
};
void *shmat(int, const void *, int);
int shmctl(int, int, struct shmid_ds *), shmdt(const void *), shmget(key_t, size_t, int);
#endif
