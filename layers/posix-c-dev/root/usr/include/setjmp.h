#ifndef _SETJMP_H
#define _SETJMP_H
typedef int jmp_buf[4], sigjmp_buf[4];
extern int __sjid;
#define setjmp(e) __builtin_setjmp(e)
#define sigsetjmp(e, m) __builtin_setjmp(e)
// old names, still in wide use
#define _setjmp(e) __builtin_setjmp(e)
#define _longjmp(e, v) longjmp(e, v)
_Noreturn void longjmp(jmp_buf, int);
_Noreturn void siglongjmp(sigjmp_buf, int);
#endif
