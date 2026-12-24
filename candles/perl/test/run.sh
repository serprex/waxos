#!/bin/sh
# Runs Perl's own tests, & those of the modules it comes with
#   sh candles/perl/test/run.sh          after ./run.sh -n -l perl, with the same CPU: linux, or wasm
#   sh candles/perl/test/run.sh t/op/    has only those whose path has that in it, & only prints what fails
# differs.txt has the test files known to fail, & why
set -e
cd "$(dirname "$0")/../../.."
. candles/perl/candle.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gzip -dc "out/src/${source##* }" | tar -xf - -C "$tmp"
t=$tmp/perl-$version
chmod -R u+w "$t"
cp -R out/waxos/perl/root/candles/perl/root/usr/lib/perl5/. "$t/lib/"
cp candles/perl/test/one.sh "$t/"
(
	cd "$t"
	# some tests look for it there, or in t/
	cp Cross/config.sh-arm-linux config.sh
	ln -s /tmp/perl perl
	ln -s ../perl t/perl
	find t/base t/cmd t/comp t/io t/re t/opbasic t/op t/uni t/mro t/lib t/class lib -name '*.t'
	# for modules that aren't built, see modules.pl
	ls -d cpan/*/t/*.t dist/*/t/*.t ext/*/t/*.t |
		grep -Ev '^[a-z]*/(DB_File|Devel-PPPort|GDBM_File|IPC-SysV|NDBM_File|ODBM_File|PerlIO-mmap|Sys-Syslog|Thread-.*|VMS-.*|Win32.*|XS-.*|threads.*|Amiga.*)/'
) | grep -F -e "${1:-/}" | LC_ALL=C sort >"$t/list"
# 8 waxos at once, each with memory of its own. Tests that share a dir have to be in the same one, as many name files by their process number
awk -v t="$t/list" '
	{ d = $1; if (d ~ /^(t|lib)\//) d = "t"; else sub(/\/t\/.*/, "", d); if (!(d in n)) { dirs[++many] = d } n[d]++; tests[d] = tests[d] $0 "\n" }
	END {
		# the most first, each to who has the least
		for (;;) {
			best = ""
			for (i = 1; i <= many; i++) if (n[dirs[i]] > 0 && (best == "" || n[dirs[i]] > n[best])) best = dirs[i]
			if (best == "") break
			to = 0
			for (i = 1; i < 8; i++) if (has[i] + 0 < has[to] + 0) to = i
			printf "%s", tests[best] >(t to)
			has[to] += n[best]
			n[best] = 0
		}
	}
' "$t/list"
for i in 0 1 2 3 4 5 6 7; do
	: >>"$t/list$i"
	CPU=${CPU:-linux} timeout 1200 ./run.sh -q -l perl -r "$t" -- sh -c '
		# not in its box, as the tests are out here
		cp /candles/perl/root/bin/perl /tmp/perl
		ln -s /candles/perl/root/usr/lib/perl5 /usr/lib/perl5
		# by themselves, as these list dirs that other tests make & remove files in
		alone="^ext/File-(Find/t/(find|taint)|Glob/t/global)[.]t\$"
		grep -vE "$alone" list$0 | xargs -n 1 -P 8 sh one.sh >got$0
		grep -E "$alone" list$0 | while read -r f; do sh one.sh "$f"; done >>got$0
	' $i &
done
wait
cat "$t"/got[0-7] >"$t/got"
for x in ok skip bad; do echo "$(grep -c "^$x " "$t/got" || :) $x"; done
sed -n 's/^bad //p' "$t/got" | LC_ALL=C sort >"$tmp/bad"
if [ $# -gt 0 ]; then cat "$tmp/bad"; exit; fi
sed 's/:.*//' "$tmp/bad" >"$tmp/fails"
sed '/^#/d; /^$/d; s/[: ].*//' candles/perl/test/differs.txt | LC_ALL=C sort | diff - "$tmp/fails"
echo ok
