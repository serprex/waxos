#ifdef _XOPEN_SOURCE
long a64l(const char *);
char *l64a(long);
double drand48(void), erand48(unsigned short *);
long lrand48(void), nrand48(unsigned short *), mrand48(void), jrand48(unsigned short *);
void srand48(long), lcong48(unsigned short *);
unsigned short *seed48(unsigned short *);
char *initstate(unsigned, char *, size_t), *setstate(char *);
int posix_openpt(int), grantpt(int), unlockpt(int), ptsname_r(int, char *, size_t);
char *ptsname(int);
#endif
