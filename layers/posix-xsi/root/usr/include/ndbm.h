#ifndef _NDBM_H
#define _NDBM_H
#include <sys/types.h>
typedef struct { void *dptr; size_t dsize; } datum;
typedef struct __dbm DBM;
#define DBM_INSERT 0
#define DBM_REPLACE 1
int dbm_clearerr(DBM *);
void dbm_close(DBM *);
int dbm_delete(DBM *, datum);
int dbm_error(DBM *);
datum dbm_fetch(DBM *, datum), dbm_firstkey(DBM *), dbm_nextkey(DBM *);
DBM *dbm_open(const char *, int, mode_t);
int dbm_store(DBM *, datum, datum, int);
#endif
