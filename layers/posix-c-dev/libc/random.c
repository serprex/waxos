// posix-xsi has a random.c that takes the place of this one, so it needs a file of its own
#include "wax.h"
#include <stdlib.h>
static Lock lock;
long random(void) {
	TAKE(&lock);
	long r = rand();
	GIVE(&lock);
	return r;
}
void srandom(unsigned s) {
	TAKE(&lock);
	srand(s);
	GIVE(&lock);
}
