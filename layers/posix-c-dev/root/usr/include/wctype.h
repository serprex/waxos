#ifndef _WCTYPE_H
#define _WCTYPE_H
#include <wchar.h>
typedef int wctype_t, wctrans_t;
typedef struct __locale *locale_t;
int iswalnum(wint_t), iswalpha(wint_t), iswblank(wint_t), iswcntrl(wint_t), iswdigit(wint_t), iswgraph(wint_t), iswlower(wint_t);
int iswprint(wint_t), iswpunct(wint_t), iswspace(wint_t), iswupper(wint_t), iswxdigit(wint_t);
int iswctype(wint_t, wctype_t);
wctype_t wctype(const char *);
wint_t towlower(wint_t), towupper(wint_t), towctrans(wint_t, wctrans_t);
wctrans_t wctrans(const char *);
int iswalnum_l(wint_t, locale_t), iswalpha_l(wint_t, locale_t), iswblank_l(wint_t, locale_t), iswcntrl_l(wint_t, locale_t), iswdigit_l(wint_t, locale_t);
int iswgraph_l(wint_t, locale_t), iswlower_l(wint_t, locale_t), iswprint_l(wint_t, locale_t), iswpunct_l(wint_t, locale_t), iswspace_l(wint_t, locale_t);
int iswupper_l(wint_t, locale_t), iswxdigit_l(wint_t, locale_t), iswctype_l(wint_t, wctype_t, locale_t);
wctype_t wctype_l(const char *, locale_t);
wint_t towlower_l(wint_t, locale_t), towupper_l(wint_t, locale_t), towctrans_l(wint_t, wctrans_t, locale_t);
wctrans_t wctrans_l(const char *, locale_t);
#endif
