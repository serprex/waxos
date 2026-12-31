// What tells a program that a timer went off or that aio has ended
#include <signal.h>
int __queue(pid_t p, int s, int code, union sigval v); // sigqueue with another code. In signal.c
// Starts a thread nobody waits for, which holds all signals. a can be NULL. Gives an errno. In timer.c
int __quiet_thread(const pthread_attr_t *a, void *(*f)(void *), void *x);
void __call_event(const struct sigevent *e, const pthread_attr_t *a); // does what SIGEV_THREAD wants
