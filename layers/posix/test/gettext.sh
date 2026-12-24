# msgfmt, gettext & ngettext
cat >fr.po <<'X'
# a header
msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\n"
"Plural-Forms: nplurals=2; plural=n > 1;\n"

#: main.c:3
msgid "hello"
msgstr "bonjour"
msgid "a\tb\n"
msgstr "\101\x42\n"
msgid "long "
"one"
msgstr "assez "
	"long"
#, fuzzy
msgid "maybe"
msgstr "peut-être"
msgid "none"
msgstr ""
msgid "file"
msgid_plural "files"
msgstr[0] "fichier"
msgstr[1] "fichiers"
msgid "summer"
msgstr "été"
domain "other"
msgid "hello"
msgstr "salut"
X
ok 0 '' msgfmt fr.po
ok 0 'messages.mo\nother.mo\n' sh -c 'ls *.mo'
mkdir -p d/fr/LC_MESSAGES d/pl/LC_MESSAGES d/C.UTF-8/LC_MESSAGES
mv messages.mo d/fr/LC_MESSAGES/app.mo
mv other.mo d/C.UTF-8/LC_MESSAGES/other.mo
export TEXTDOMAINDIR=$PWD/d LC_ALL=C.UTF-8 LANGUAGE=fr
ok 0 'bonjour' gettext app hello
ok 0 'bonjour' gettext -d app hello
ok 0 'bonjour' gettext -d no app hello
ok 0 'bonjour' env TEXTDOMAIN=app gettext hello
ok 0 'hello' gettext hello
ok 0 'bonjour none x\n' gettext -d app -s hello none x
ok 0 'bonjour x' gettext -d app -ns hello x
ok 0 'assez long' gettext app 'long one'
ok 0 'maybe' gettext app maybe
ok 0 'AB\n' gettext -e app 'a\tb\n'
ok 0 'a\\tb' gettext -E app 'a\tb'
ok 0 'a\001Ab' gettext -e app 'a\1\x41\142\cd'
# the locale's own dir, after those in LANGUAGE
ok 0 'salut' gettext other hello
ok 0 'salut' env LANGUAGE= gettext other hello
# without its codeset, modifier & territory
ok 0 'bonjour' env LANGUAGE=de:fr_CA.UTF-8@euro gettext app hello
# C isn't translated
ok 0 'hello' env LC_ALL=C gettext app hello
ok 0 'hello' env LC_ALL= LANG= LC_MESSAGES= gettext app hello
ok 0 'bonjour' env LC_ALL= LC_MESSAGES=C.UTF-8 gettext app hello
# & ASCII can't have what isn't in it
ok 0 '\303\251t\303\251' gettext app summer
ok 0 'summer' env LC_ALL= LC_MESSAGES=C.UTF-8 LC_CTYPE=C gettext app summer
ok 0 'fichier' ngettext app file files 0
ok 0 'fichier' ngettext app file files 1
ok 0 'fichiers' ngettext app file files 2
ok 0 'fichier' gettext app file
ok 0 'cat' ngettext app cat cats 1
ok 0 'cats' ngettext app cat cats 0
bad 2 '' ngettext app file files x
bad 2 '' ngettext file files
bad 2 '' gettext
bad 2 '' gettext a b c
# Polish has three
cat >pl.po <<'X'
msgid ""
msgstr "charset=UTF-8\nnplurals=3; plural=(n==1 ? 0 : n%%10>=2 && n%%10<=4 && (n%%100<10 || n%%100>=20) ? 1 : 2);"
msgid "file"
msgid_plural "files"
msgstr[0] "plik"
msgstr[1] "pliki"
msgstr[2] "plik\303\263w"
X
sed 's/%%/%/g' pl.po >pl2.po
ok 0 '' msgfmt -o d/pl/LC_MESSAGES/app.mo pl2.po
ok 0 '\060plik\303\263w 1plik 2pliki 4pliki 5plik\303\263w 12plik\303\263w 22pliki 112plik\303\263w 121plik\303\263w ' sh -c 'for n in 0 1 2 4 5 12 22 112 121; do echo "$n$(LANGUAGE=pl ngettext app file files $n)"; done | tr "\n" " "'
# what's wrong in the expression, or in the file, only means there's no translation
for p in 'n/0' '7' '(n' 'n n' '' 'n && 1/n'; do
	printf 'msgid ""\nmsgstr "nplurals=2; plural=%s;"\nmsgid "a"\nmsgid_plural "b"\nmsgstr[0] "A"\nmsgstr[1] "B"\n' "$p" >p.po
	msgfmt -o d/pl/LC_MESSAGES/p.mo p.po
	echo "$(LANGUAGE=pl ngettext p a b 0) $(LANGUAGE=pl ngettext p a b 1)"
done >got
ok 0 'A A\nb a\nb a\nb a\nb a\nA B\n' cat got
for n in 10 27 40 90; do
	head -c $n d/fr/LC_MESSAGES/app.mo >d/pl/LC_MESSAGES/cut.mo
	LANGUAGE=pl gettext cut hello
done >got
ok 0 'hellohellohellohello' cat got

# msgfmt's options
ok 0 '' msgfmt -f -o fuzzy fr.po
ok 0 '' sh -c 'mkdir d/fz d/fz/LC_MESSAGES; mv fuzzy d/fz/LC_MESSAGES/f.mo'
ok 0 'peut-\303\252tre' env LANGUAGE=fz gettext f maybe
ok 0 'x.mo\ny.mo\n' sh -c 'msgfmt -S -o x fr.po; msgfmt -S -o y.mo fr.po; ls [xy]*'
ok 0 '' sh -c 'mkdir in; mv pl2.po in; msgfmt -D nosuch -D in -o z pl2.po'
printf 'msgid "a\\n"\nmsgstr "b"\n' >nl.po
ok 0 '' msgfmt -o z nl.po
bad 1 '' msgfmt -cv -o z2 nl.po
ok 1 '' test -e z2
printf '#, c-format\nmsgid "%%d of %%s"\nmsgstr "%%2$s, %%1$i"\n' >f1.po
printf '#, c-format\nmsgid "%%d of %%s"\nmsgstr "%%s, %%d"\n' >f2.po
printf '#, no-c-format\nmsgid "%%d of %%s"\nmsgstr "%%s, %%d"\n' >f3.po
ok 0 '' msgfmt -cv -o z f1.po
bad 1 '' msgfmt -cv -o z f2.po
ok 0 '' msgfmt -cv -o z f3.po
printf 'msgid "a"\nmsgid_plural "b"\nmsgstr[0] "x"\n' >e1.po
bad 1 '' msgfmt -o z e1.po
printf 'msgid "a"\n' >e2.po
bad 1 '' msgfmt -o z e2.po
printf 'msgid a\nmsgstr "x"\n' >e3.po
bad 1 '' msgfmt -o z e3.po
bad 1 '' msgfmt nosuch.po
bad 2 '' msgfmt
