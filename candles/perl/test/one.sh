# Runs one of Perl's tests, whose path from the top of the source is $1. Prints ok, skip or bad, & what's wrong. candle.sh starts it there.
# It's given what Perl's t/TEST gives it
# xargs runs it once for an empty list too
[ $# -gt 0 ] || exit 0
export PERL_CORE=1
case $1 in
t/*) cd t; f=${1#t/} init=-MTestInit up=.. ;;
lib/*) cd t; f=../$1 init=-MTestInit=U1 up=.. ;;
ext/File-Glob/*) cd t; f=../$1 init=-MTestInit up=.. ;;
*) cd "${1%%/t/*}"; f=t/${1#*/t/} init=-MTestInit=U2T up=../.. ;;
esac
case $1 in
cpan/Compress-Raw-* | cpan/Getopt-Long/* | cpan/IO-Compress/* | cpan/MIME-Base64/* | cpan/parent/* | cpan/Pod-Simple/* | cpan/podlators/* | cpan/Test-Simple/* | \
	cpan/Tie-RefHash/* | cpan/Unicode-Collate/* | dist/Unicode-Normalize/*) init=$init,NC ;;
esac
# & those that change dir want full paths
case $1 in
cpan/Archive-Tar/* | cpan/AutoLoader/* | cpan/CPAN/* | cpan/Encode/* | cpan/ExtUtils-*/* | cpan/File-Fetch/* | cpan/IPC-Cmd/* | cpan/Module-Load/* | \
	cpan/Module-Load-Conditional/* | cpan/Pod-Simple/* | cpan/Test-Simple/* | cpan/podlators/* | dist/ExtUtils-ParseXS/* | dist/Tie-File/*) init=$init,A ;;
esac
# -T has to be given here too
flags=$(sed -n '1s/^#!.*perl.* \(-[a-zA-Z]*[tT]\).*/\1/p' "$f")
# tr, as some print NULs
timeout 100 /tmp/perl $flags -I "$up" "$init" "$f" 2>/dev/null </dev/null | tr -d '\000' | awk -v f="$1" '
	/^1\.\.[0-9]+/ { plan = substr($1, 4) + 0; skip = !plan; if ($2 == "todo") for (i = 3; i <= NF; i++) todo[$i + 0] = 1 }
	/^ok/ || /^not ok.*# *TODO/ { ok++; next }
	/^not ok/ && $3 + 0 in todo { ok++; next }
	/^not ok/ { bad = bad " " $3 }
	END {
		if (skip) print "skip " f
		else if (bad == "" && plan && ok == plan) print "ok " f
		else print "bad " f ":" (bad == "" ? " " ok + 0 " of " plan + 0 : substr(bad, 1, 60))
	}
'
