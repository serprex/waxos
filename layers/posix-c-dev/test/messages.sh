# gettext & catopen, with what msgfmt & gencat make, & which locale each category has
cat >t.c <<'X'
#include <errno.h>
#include <libintl.h>
#include <locale.h>
#include <nl_types.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
#define S(a, b) T(!strcmp(a, b))
int main(void) {
	char all[64];
	setenv("LANGUAGE", "xx:fr", 1);
	S(bindtextdomain("app", "d//"), "d//");
	S(textdomain("app"), "app");
	// C has no translations
	S(gettext("hello"), "hello");
	S(ngettext("file", "files", 2), "files");
	T(setlocale(LC_MESSAGES, "C.UTF-8") != NULL);
	S(setlocale(LC_CTYPE, NULL), "C");
	errno = 7;
	S(gettext("hello"), "bonjour");
	S(gettext("nothing"), "nothing");
	S(ngettext("file", "files", 0), "fichier");
	S(ngettext("file", "files", 2), "fichiers");
	S(ngettext("cat", "cats", 1), "cat");
	S(ngettext("cat", "cats", 2), "cats");
	T(errno == 7);
	S(dgettext("other", "hello"), "hello");
	S(dngettext("app", "file", "files", 5), "fichiers");
	S(dcngettext("app", "file", "files", 5, LC_MESSAGES), "fichiers");
	S(dcgettext("app", "hello", LC_MESSAGES), "bonjour");
	// LC_TIME is still C
	S(dcgettext("app", "hello", LC_TIME), "hello");
	T(setlocale(LC_TIME, "C.UTF-8") != NULL);
	S(dcgettext("app", "hello", LC_TIME), "salut");
	// ASCII has no é
	S(gettext("summer"), "summer");
	S(bind_textdomain_codeset("app", "UTF-8"), "UTF-8");
	S(gettext("summer"), "\303\251t\303\251");
	char *kept = gettext("hello");
	unsetenv("LANGUAGE");
	S(gettext("hello"), "hi there");
	S(kept, "bonjour");

	// all of it as one string
	strcpy(all, setlocale(LC_ALL, NULL));
	S(setlocale(LC_ALL, "C"), "C");
	S(gettext("hello"), "hello");
	T(setlocale(LC_ALL, all) != NULL);
	S(setlocale(LC_MESSAGES, NULL), "C.UTF-8");
	S(setlocale(LC_CTYPE, NULL), "C");
	S(setlocale(LC_ALL, NULL), all);
	T(!setlocale(LC_ALL, "C/11111x") && !setlocale(LC_ALL, "C/1"));
	S(setlocale(LC_ALL, "C.UTF-8"), "C.UTF-8");
	S(setlocale(LC_ALL, "C"), "C");
	locale_t l = newlocale(LC_MESSAGES_MASK, "C.UTF-8", 0), m = newlocale(LC_CTYPE_MASK, "C.UTF-8", l);
	S(gettext_l("hello", l), "hi there");
	S(dngettext_l("app", "file", "files", 1, l), "file");
	S(getlocalename_l(LC_CTYPE, l), "C");
	S(getlocalename_l(LC_CTYPE, m), "C.UTF-8");
	S(getlocalename_l(LC_MESSAGES, m), "C.UTF-8");
	S(getlocalename_l(LC_TIME, m), "C");
	uselocale(l);
	S(gettext("hello"), "hi there");
	uselocale(LC_GLOBAL_LOCALE);
	S(gettext("hello"), "hello");

	nl_catd c = catopen("./c.cat", 0);
	T(c != (nl_catd)-1);
	S(catgets(c, 1, 1, "no"), "one");
	S(catgets(c, 1, 300, "no"), "three\nhundred\\");
	S(catgets(c, 5, 2, "no"), "");
	errno = 0;
	S(catgets(c, 2, 1, "no"), "no");
	T(errno == ENOMSG);
	T(!catclose(c));
	errno = 0;
	T(catopen("./nosuch", 0) == (nl_catd)-1 && errno == ENOENT);
	errno = 0;
	T(catopen("./t.c", 0) == (nl_catd)-1 && errno == ENOENT);
	errno = 0;
	T(catopen("", 0) == (nl_catd)-1 && errno == ENOENT);
	T(catclose((nl_catd)-1) == -1);
	return bad;
}
X
mkdir -p d/fr/LC_MESSAGES d/fr/LC_TIME d/C.UTF-8/LC_MESSAGES
cat >a.po <<'X'
msgid ""
msgstr "charset=UTF-8\nnplurals=2; plural=n>1;"
msgid "hello"
msgstr "bonjour"
msgid "summer"
msgstr "été"
msgid "file"
msgid_plural "files"
msgstr[0] "fichier"
msgstr[1] "fichiers"
X
printf 'msgid "hello"\nmsgstr "salut"\n' >b.po
printf 'msgid "hello"\nmsgstr "hi there"\n' >c.po
ok 0 '' msgfmt -o d/fr/LC_MESSAGES/app.mo a.po
ok 0 '' msgfmt -o d/fr/LC_TIME/app.mo b.po
ok 0 '' msgfmt -o d/C.UTF-8/LC_MESSAGES/app.mo c.po
ok 0 '' sh -c 'printf "1 one\n300 three\\\\nhundred\\\\\\\\\n\$set 5\n2 \n" | gencat c.cat -'
ok 0 '' c17 t.c
ok 0 '' ./a.out
