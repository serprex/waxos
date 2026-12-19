#ifndef _STDARG_H
#define _STDARG_H
typedef char *va_list;
#define va_start(ap, last) __builtin_va_start(ap, last)
#define va_arg(ap, t) __builtin_va_arg(ap, t)
#define va_copy(a, b) ((void)((a) = (b)))
#define va_end(ap) ((void)(ap))
#endif
