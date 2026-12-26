# Perl 5, with the modules it comes with. Those in C are all linked in, as there's no dlopen
version=5.42.0
source='https://www.cpan.org/src/5.0/perl-5.42.0.tar.gz e093ef184d7f9a1b9797e2465296f55510adb6dab8842b0c3ed53329663096dc'
needs=posix
tools=posix-xsi
wants='cwd net /etc/resolv.conf'
run='perl -dE0'
# config is what differs from the config that Perl has for 32 bit ARM
configure() {
	awk '
		function set(k, v) { val[k] = v; if (!(k in at)) { at[k] = ++n; key[n] = k } }
		FNR == NR {
			if (/^#/ || !NF) next
			if ($1 == "on" || $1 == "off") { for (i = 2; i <= NF; i++) set($i, $1 == "on" ? "define" : "undef"); next }
			i = index($0, "=")
			set(substr($0, 1, i - 1), substr($0, i + 1))
			next
		}
		{ k = substr($0, 1, index($0, "=") - 1) }
		k in at { if (!done[k]++) print k "=\047" val[k] "\047"; next }
		{ print }
		END { for (i = 1; i <= n; i++) if (!done[key[i]]) print key[i] "=\047" val[key[i]] "\047" }
	' ../config Cross/config.sh-arm-linux >config.sh
	sh ./config_h.SH
	echo '#include "waxos.h"' >>config.h
}
c() { c17 -I ../include -I . -D _XOPEN_SOURCE=800 -D NO_ENV_ARRAY_IN_MAIN "$@"; }
# all of Perl but its modules, & miniperl, which builds those
core() {
	c -o makemap generate_uudmap.c
	./makemap uudmap.h bitcount.h mg_data.h
	echo '#define PERL_GIT_UNPUSHED_COMMITS' >git_version.h
	cp ../hosts.c .
	# vutil.c is included by util.c
	c -c -D PERL_CORE $(ls *.c | grep -Ev '^(generate_uudmap|malloc|vutil|perl|op|universal|miniperlmain|perlmain)\.c$')
	mkdir -p mini
	(cd mini && for f in perl op universal miniperlmain; do
		c17 -I ../../include -I .. -D _XOPEN_SOURCE=800 -D NO_ENV_ARRAY_IN_MAIN -c -D PERL_CORE -D PERL_IS_MINIPERL -D PERL_EXTERNAL_GLOB ../$f.c
	done)
	c -o miniperl *.o mini/*.o
	c -c -D PERL_CORE -D 'PERL_BUILD_DATE=""' perl.c op.c universal.c
}
# lib/ less its tests, docs that aren't in a .pm, & what the Unicode tables were made from
library() {
	(cd lib && find . -type f ! -name '*.t' ! -name '*.pod' ! -name '*.orig' ! -name '*.PL' ! -name '*.e2x' ! -name '*test.pl' \
		! -name TestProp.pl ! -name dbm_filter_util.pl ! -name buildcustomize.pl ! -path '*/t/*' ! -path './unicore/*.txt' \
		! -path ./unicore/mktables ! -path ./unicore/mktables.lst ! -path ./unicore/Makefile ! -name 'README*' ! -name .gitignore
	for f in Blocks SpecialCasing NamedSequences; do echo ./unicore/$f.txt; done) >files
	mkdir -p "$root/usr/lib/perl5"
	(cd lib && pax -r -w "$root/usr/lib/perl5" <../files)
}
build() {
	# so what Perl makes doesn't have its hashes in another order each time
	export PERL_HASH_SEED=0
	cd perl-$version
	configure
	core
	echo '$Config::Git_Data = ""; 1;' >lib/Config_git.pl
	mini=$PWD/miniperl
	"$mini" -Ilib write_buildcustomize.pl
	"$mini" -Ilib configpm
	"$mini" -Ilib ../modules.pl pm
	# from here on lib/ has it all
	rm lib/buildcustomize.pl
	"$mini" -Ilib lib/unicore/mktables -C lib/unicore -P pod -makelist -p
	# it calls strncasecmp
	sed 's/^#include <time.h>/&\
#include <strings.h>/' cpan/Time-Piece/Piece.xs >Piece.xs
	cat Piece.xs >cpan/Time-Piece/Piece.xs
	"$mini" -Ilib ../modules.pl xs
	c -c perlmain.c
	c -o "$root/bin/perl" *.o $(cat objects)
	strip "$root/bin/perl"
	library
	for f in json_pp piconv prove shasum; do
		(cd utils && "$mini" -I../lib $f.PL)
		cp utils/$f "$root/bin/"
	done
}
