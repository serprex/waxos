# xgettext, & that msgfmt can read what it writes
cat >a.c <<'X'
#include "no.h"
// gettext("no")
/* gettext("no"), and
   gettext("no") */
char *gettext(const char *);
#define i18n(s) gettext(s)
int main(void) {
	puts(gettext("hello"));
	puts(gettext("two " /* parts */
		"lines\n"));
	printf(ngettext("%d file", "%d files", n), n);
	puts(dgettext("app", "tab\tquote\" \\ \x41" "B \u00e9 \
on"));
	puts(gettext('"' ? "no" : "no"));
	puts(gettext("hello")), puts(i18n("mine"));
	f(gettext((int[]){1, 2}[0], "no"), dcngettext(0, "one", gettext("no") + 1, g("x", 2), 1));
	h(1, "third", "fourth"), dcgettext_l(d, "last", LC_TIME, l), gettext("");
}
X
cat >all.po <<'X'
domain "messages"
msgid ""
msgstr "Content-Type: text/plain; charset=UTF-8\nPlural-Forms: nplurals=2; plural=n != 1;\n"
msgid "hello"
msgstr ""
msgid "two lines\n"
msgstr ""
msgid "%d file"
msgid_plural "%d files"
msgstr[0] ""
msgstr[1] ""
msgid "tab\tquote\" \\ AB é on"
msgstr ""
# msgid "hello"
# msgstr ""
msgid "no"
msgstr ""
msgid "last"
msgstr ""
X
ok 0 '' xgettext a.c
ok 0 '' cmp messages.po all.po
ok 0 '' msgfmt messages.po
ok 0 '' xgettext -K '' -K h:3 -K i18n -n -d app a.c
ok 0 '#: a.c:15\nmsgid "mine"\nmsgstr ""\n#: a.c:17\nmsgid "fourth"\nmsgstr ""\n' tail -n +4 app.po
# -j adds only what's new, as a comment if it's there
echo 'int x = h(gettext("later"), "a", "b", gettext("last"));' >b.c
ok 0 '' xgettext -j -K h:2,03 b.c
ok 0 'msgid "last"\nmsgstr ""\nmsgid "later"\nmsgstr ""\nmsgid "a"\nmsgid_plural "b"\nmsgstr[0] ""\nmsgstr[1] ""\n# msgid "last"\n# msgstr ""\n' tail -n 10 messages.po
mkdir -p p
printf 'msgid ""\n"a"\nmsgstr "b"\n' >x.po
ok 0 '' xgettext -a -p p -x x.po b.c
ok 0 'msgid "later"\nmsgstr ""\nmsgid "b"\nmsgstr ""\nmsgid "last"\nmsgstr ""\n' tail -n +4 p/messages.po
ok 0 '' sh -c 'xgettext -nd in - <b.c'
ok 0 '#: -:1\n' sed -n 4p in.po
bad 1 '' xgettext nosuch.c
bad 1 '' xgettext -x nosuch.po a.c
bad 2 '' xgettext
bad 2 '' xgettext -K 1x a.c
