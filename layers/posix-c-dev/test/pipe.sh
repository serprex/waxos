# pipe as the first thing a program does with fds: its read end has to see the write end close
printf '#include <stdio.h>\n#include <unistd.h>\nint main(void) { int p[2]; char b[9]; pipe(p); close(p[1]); printf("%%d\\n", (int)read(p[0], b, 9)); }\n' >p.c
ok 0 '' c17 -o p p.c
ok 0 '0\n' ./p
