#ifndef _SETJMP_H
#define _SETJMP_H
typedef int jmp_buf[4], sigjmp_buf[8];
extern _Thread_local int __sjid;
#define setjmp(e) __builtin_setjmp(e)
int *__sigsave(sigjmp_buf, int);
#define sigsetjmp(e, m) __builtin_setjmp(__sigsave(e, m))
_Noreturn void longjmp(jmp_buf, int);
_Noreturn void siglongjmp(sigjmp_buf, int);
#endif
