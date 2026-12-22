#ifndef _LIBINTL_H
#define _LIBINTL_H
typedef struct __locale *locale_t;
char *gettext(const char *), *dgettext(const char *, const char *), *dcgettext(const char *, const char *, int);
char *ngettext(const char *, const char *, unsigned long), *dngettext(const char *, const char *, const char *, unsigned long);
char *dcngettext(const char *, const char *, const char *, unsigned long, int);
char *gettext_l(const char *, locale_t), *dgettext_l(const char *, const char *, locale_t), *dcgettext_l(const char *, const char *, int, locale_t);
char *ngettext_l(const char *, const char *, unsigned long, locale_t), *dngettext_l(const char *, const char *, const char *, unsigned long, locale_t);
char *dcngettext_l(const char *, const char *, const char *, unsigned long, int, locale_t);
char *textdomain(const char *), *bindtextdomain(const char *, const char *), *bind_textdomain_codeset(const char *, const char *);
#endif
