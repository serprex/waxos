# Perl's own tests, & those of the modules it comes with. differs.txt has the test files known to fail, & why
only=/	# just those whose path has this in it, as t/op/. Then all that fail are printed, & it fails if any do
tools="$tools posix-xsi" wants=net
build() {
	cp one.sh "../perl-$version/"
	cd "../perl-$version"
	cp -R /usr/lib/perl5/. lib/
	cp /bin/perl /tmp/perl
	# some tests look for it there, or in t/
	cp Cross/config.sh-arm-linux config.sh
	ln -s /tmp/perl perl
	ln -s ../perl t/perl
	{
		find t/base t/cmd t/comp t/io t/re t/opbasic t/op t/uni t/mro t/lib t/class lib -name '*.t'
		# for modules that aren't built, see modules.pl
		ls -d cpan/*/t/*.t dist/*/t/*.t ext/*/t/*.t |
			grep -Ev '^[a-z]*/(DB_File|Devel-PPPort|GDBM_File|IPC-SysV|NDBM_File|ODBM_File|PerlIO-mmap|Sys-Syslog|Thread-.*|VMS-.*|Win32.*|XS-.*|threads.*|Amiga.*)/'
	} | grep -F -e "$only" | sort >list
	# by themselves, as these list dirs that other tests make & remove files in
	alone='^ext/File-(Find/t/(find|taint)|Glob/t/global)[.]t$'
	grep -vE "$alone" list | xargs -n 1 -P 32 sh one.sh >got
	{ grep -E "$alone" list || :; } | while read -r f; do sh one.sh "$f"; done >>got
	for x in ok skip bad; do echo "$(grep -c "^$x " got || :) $x"; done
	sed -n 's/^bad //p' got | sort >bad
	if [ "$only" != / ]; then cat bad; [ ! -s bad ]; return; fi
	sed 's/:.*//' bad >fails
	sed '/^#/d; /^$/d; s/[: ].*//' ../test/differs.txt | sort | diff - fails
}
