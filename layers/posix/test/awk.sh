# wawk's own tests: the tree of each parse/NAME.awk is NAME.ast, & run/NAME.awk on NAME.in writes NAME.out
t=/src/wawk/test
for f in $t/parse/*.awk; do
	awk --ast -f "$f" >got 2>&1
	ok 0 '' cmp got "${f%.awk}.ast"
done
for f in $t/run/*.awk; do
	b=${f%.awk}
	set -- -f "$f"
	[ ! -f "$b.in" ] || set -- "$@" "$b.in"
	awk "$@" </dev/null >got 2>&1
	ok 0 '' cmp got "$b.out"
done

# options
ok 0 'b\n' awk -Ft 'BEGIN { $0 = "a\tb"; print $2 }'
ok 0 'b c\n' awk -F : -v 'x=c\n' -vy=1 'BEGIN { $0 = "a:b"; printf "%s %s", $2, x }'
printf 'BEGIN { print 1 }' >a.awk
printf 'END { print NR }\n' >b.awk
printf 'x\ny\n' | ok 0 '1\n2\n' awk -f a.awk -f b.awk
printf 'BEGIN { print "in" }' | ok 0 'in\n' awk -f -
ok 0 '3 awk -x --\n' awk 'BEGIN { print ARGC, ARGV[0], ARGV[1], ARGV[2] }' -x --
ok 0 '-v\n' awk -- 'BEGIN { print ARGV[1] }' -v
printf '#!/bin/awk -f\nBEGIN { print ARGC, ARGV[1] }\n' >s
ok 0 '2 -v\n' awk -f s -v
bad 2 '' awk
bad 2 '' awk -f none
bad 2 '' awk -v 1x 'BEGIN { }'
bad 2 '' awk -Q
bad 2 '' awk '{ print' 
bad 2 '' awk '/a(/'
ok 3 '' awk 'BEGIN { exit 3 }'
# bytes that aren't UTF-8, in arguments, variables & file names
b=$(printf 'a\351b')
ok 0 '3 a\351b\n' awk 'BEGIN { print length(ARGV[1]), ARGV[1] }' "$b"
ok 0 '3 1\n' sh -c 'X=$1 awk "BEGIN { print length(ENVIRON[\"X\"]), ENVIRON[\"X\"] == ARGV[1] }" "$1"' sh "$b"
ok 0 'a\351b\na\351b\n' sh -c 'mkdir n; cd n; echo "$1" >"$1"; cat "$1"; ls; cd ..; rm -r n' sh "$b"

# commands & files
ok 0 'x\n3 0\n' awk 'BEGIN { system("echo x"); a = system("exit 3"); print a, close("none") + 1 }'
ok 0 'b\na\n' awk 'BEGIN { print "b" | "cat"; close("cat"); print "a" | "cat" }'
# these write to commands that may have ended, which would end awk by PIPE
nopipe() { sh -c 'trap "" PIPE; exec "$@"' sh "$@"; }
ok 0 '4\n' nopipe awk 'BEGIN { print "x" | "exit 4"; print close("exit 4") }'
# a command that ended before we write to it: close & fflush still work, but there's an end to printing to it
ok 0 '4\n0\n' nopipe awk 'BEGIN { print "x" | "exit 4"; while (("sleep 0.3" | getline) > 0) ; print close("exit 4"); print "y" | "exit 5"; print "z" | "exit 6"; system("sleep 0.3"); print fflush() }'
ok 0 '-1 4\n' nopipe awk 'BEGIN { c = "exit 4"; print "x" | c; system("sleep 0.3"); print "y" | c; r = fflush(c); print r, close(c) }'
bad 2 '' nopipe awk 'BEGIN { while (1) print "x" | "exit 4" }'
ok 141 '' awk 'BEGIN { while (1) print "x" | "exit 4" }'
ok 0 '1 a 0 -1\n' awk 'BEGIN { r = "echo a" | getline x; s = "echo a" | getline y; print r, x, s, (getline z < "none") }'
ok 0 '1\n2\n' awk 'BEGIN { print 1 >"o"; close("o"); print 2 >>"o"; close("o"); while ((getline l <"o") > 0) print l }'
bad 2 '' awk 'BEGIN { print 1 >"none/o" }'
bad 2 '' awk 1 none

# regexes: escapes in & out of [ ], bytes, no back-references, & a text that's longer than what's looked at first
ok 0 '1 1 1 0\n' awk 'BEGIN { print "a]b" ~ /a[\]x]b/, "a\tb" ~ /a[\t]b/, "a/b" ~ /a\/b/, "aa" ~ /(a)\1/ }'
ok 0 '1 2\n' awk 'BEGIN { print "a\0b" ~ /a\000b/, match("a\0b", "\0") }'
ok 0 '2 2\n' awk 'BEGIN { match("a\303\251b", /[^a-z]+/); print RSTART, RLENGTH }'
awk 'BEGIN { for (i = 0; i < 300; i++) printf "%d%s12", i, i % 50 ? "x" : sprintf("%2000s", "") }' >long
ok 0 '300 1 299\n' awk 'BEGIN { RS = "[x ]+12" } NR == 2 { a = $0 } { n = $0 } END { print NR, a, n }' long
# more regexes than there's room for at once
ok 0 '2000 1\n' awk 'BEGIN { for (i = 0; i < 2000; i++) n += ("x" i "y") ~ ("^x" i "y$"); print n, "ab" ~ /^ab$/ }'
# more states than a DFA has room for
ok 0 '1 0\n' awk 'BEGIN { for (i = 0; i < 4000; i++) { x = (x * 69069 + 1) % 65536; s = s (x > 32768 ? "a" : "b") }
	r = "(a|b)*a(a|b)(a|b)(a|b)(a|b)(a|b)(a|b)(a|b)(a|b)(a|b)(a|b)(a|b)(a|b)c*$"
	print s "abbbbbbbbbbbb" ~ r, s "abbbbbbbbbbbbb" ~ r }'

# @include: from the dir of the file that has it, once each, & errors say which file
mkdir -p i/lib
printf 'function f(x) { return x + 1 }\n' >i/lib/f.awk
printf '@include "f.awk"\nfunction g(x) { return f(x) * 2 }' >i/lib/g.awk
printf '@include "lib/g.awk"\n@include "lib/f.awk" # again\n@include "lib/g.awk"\nBEGIN { print g(2) }\n' >i/m.awk
ok 0 '6\n' awk -f i/m.awk
printf 'BEGIN { print f(2) }' >i/b.awk
ok 0 '6\n3\n' awk -f i/m.awk -f i/b.awk
ok 0 '3\n' awk '@include "i/lib/f.awk"
BEGIN { print f(2) }'
printf '\nBEGIN { print 1 +* 2 }\n' >i/bad.awk
ok 0 'wawk: syntax error at source line 2 of i/bad.awk: unexpected *\n' sh -c 'awk "@include \"i/bad.awk\"" 2>&1; :'
printf '@include "bad.awk"\n' >i/n.awk
printf '@include "lib/f.awk"\n\nBEGIN { print 1 +* 2 }\n' >i/after.awk
ok 0 'wawk: syntax error at source line 3: unexpected *\n' sh -c 'awk -f i/after.awk 2>&1; :'
bad 2 '' awk -f i/n.awk
bad 2 '' awk '@include "i/none.awk"'
bad 2 '' awk '@include f'
bad 2 '' awk '@'
