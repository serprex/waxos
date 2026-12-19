#ifndef _WCTYPE_H
#define _WCTYPE_H
#include <wchar.h>
typedef int wctype_t, wctrans_t;
int iswalnum(wint_t), iswalpha(wint_t), iswblank(wint_t), iswcntrl(wint_t), iswdigit(wint_t), iswgraph(wint_t), iswlower(wint_t);
int iswprint(wint_t), iswpunct(wint_t), iswspace(wint_t), iswupper(wint_t), iswxdigit(wint_t);
int iswctype(wint_t, wctype_t);
wctype_t wctype(const char *);
wint_t towlower(wint_t), towupper(wint_t), towctrans(wint_t, wctrans_t);
wctrans_t wctrans(const char *);
#endif
