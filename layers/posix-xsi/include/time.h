#ifdef _XOPEN_SOURCE
char *strptime(const char *restrict, const char *restrict, struct tm *restrict);
extern int getdate_err;
struct tm *getdate(const char *);
#endif
