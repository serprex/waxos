// posix-xsi has a random.c that takes the place of this one, so it needs a file of its own
#include <stdlib.h>
long random(void) { return rand(); }
void srandom(unsigned s) { srand(s); }
