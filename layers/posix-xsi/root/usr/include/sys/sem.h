#ifndef _SYS_SEM_H
#define _SYS_SEM_H
#include <sys/ipc.h>
#define SEM_UNDO 010000
#define GETPID 11
#define GETVAL 12
#define GETALL 13
#define GETNCNT 14
#define GETZCNT 15
#define SETVAL 16
#define SETALL 17
struct semid_ds { struct ipc_perm sem_perm; unsigned short sem_nsems; time_t sem_otime, sem_ctime; };
struct sembuf { unsigned short sem_num; short sem_op, sem_flg; };
int semget(key_t, int, int), semop(int, struct sembuf *, size_t), semctl(int, int, int, ...);
#endif
