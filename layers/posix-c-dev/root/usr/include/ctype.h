#ifndef _CTYPE_H
#define _CTYPE_H
typedef struct __locale *locale_t;
int isalnum(int), isalpha(int), isblank(int), iscntrl(int), isdigit(int), isgraph(int), islower(int);
int isprint(int), ispunct(int), isspace(int), isupper(int), isxdigit(int), tolower(int), toupper(int);
int isalnum_l(int, locale_t), isalpha_l(int, locale_t), isblank_l(int, locale_t), iscntrl_l(int, locale_t), isdigit_l(int, locale_t), isgraph_l(int, locale_t);
int islower_l(int, locale_t), isprint_l(int, locale_t), ispunct_l(int, locale_t), isspace_l(int, locale_t), isupper_l(int, locale_t), isxdigit_l(int, locale_t);
int tolower_l(int, locale_t), toupper_l(int, locale_t);
#endif
