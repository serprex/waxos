#ifndef _LIBINTL_H
#define _LIBINTL_H
char *gettext(const char *), *dgettext(const char *, const char *), *dcgettext(const char *, const char *, int);
char *ngettext(const char *, const char *, unsigned long), *dngettext(const char *, const char *, const char *, unsigned long);
char *dcngettext(const char *, const char *, const char *, unsigned long, int);
char *textdomain(const char *), *bindtextdomain(const char *, const char *), *bind_textdomain_codeset(const char *, const char *);
#endif
