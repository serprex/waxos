# sh: the language. Scripts come from here-docs, so they're as they'd be in a file
# quotes & parameters
ok 0 'a  b $x c\\ d"e\n' sh -c 'x=1; echo "a  b" '\''$x'\'' c\\ "d\"e"'
ok 0 'a\tbA\n' sh -c "echo \$'a\\tb\\x41'"
ok 0 'def d2 set set alt\n' sh -c 'echo ${y:-def} ${y-d2} ${y:=set} $y ${y:+alt}'
ok 0 '|c|\n' sh -c 'y=; echo "${y-a}|${y:-c}|"'
ok 0 'abc.def abc def.ghi ghi 11\n' sh -c 'x=abc.def.ghi; echo ${x%.*} ${x%%.*} ${x#*.} ${x##*.} ${#x}'
ok 0 'a*b *a*b\n' sh -c 'set -f; x="a*a*b" p="a*"; echo ${x#"$p"} ${x#$p}'
bad 2 '' sh -c 'echo ${zz?gone}; echo no'
bad 2 '' sh -uc 'echo $zz; echo no'
ok 0 '[a b][c]\n[a b c]\n0\n' sh -c 'set -- "a b" c; printf "[%s]" "$@"; echo; echo "[$*]"; shift 2; for i in "$@"; do echo no; done; echo $#'
ok 0 '11 j\n' sh -c 'echo $# ${10}' s a b c d e f g h i j k
ok 0 '1\n' sh -c 'a=1 b=$a; echo $b'
# splitting & file names
ok 0 '4 <a><b><><c>\n' sh <<'E'
IFS=:
x=a:b::c
set -- $x
unset IFS
printf '%s ' $#; printf '<%s>' "$@"; echo
E
ok 0 '4<a><b><><c>\n' sh <<'E'
IFS=' :' x=' a : b :: c:'
set -- $x
printf $#; printf '<%s>' "$@"; echo
E
mkdir shg shg/d
: >shg/b >shg/a1 >shg/a2 >shg/.h >shg/d/x
ok 0 'a1 a2\na1 a2\n*\nd/x\n.h\nz*\na*\n' sh -c 'cd shg; echo a*; echo [a]?; echo "*"; echo */x; echo .h*; echo z*; set -f; echo a*'
# arithmetic
ok 0 '10 3 -1 -3 16 1 2 31 15\n' sh -c 'echo $((2*3+4)) $((10/3)) $((-7%3)) $((-7/2)) $((1<<4)) $((5>3&&!0)) $((0?1:2)) $((0x1f)) $((017))'
ok 0 '5 7 3 0 u\n' sh -c 'echo $((x=5)) $((x+=2)) $((x/2)) $((0&&(y=1))) ${y-u}'
bad 2 '' sh -c 'echo $((1/0)); echo no'
# commands in words
ok 0 'a b\nx y\nin\n' sh <<'E'
echo `echo \`echo a\`` $(echo b)
x=$(echo x; echo y; echo)
echo $x
echo $(case a in a) echo in;; esac)
E
ok 0 '3\n' sh -c 'x=$(exit 3); echo $?'
# here-docs
ok 0 'v 3 q $v\n\\$v `x`\nin\n\ttab\nafter\n' sh <<'E'
v=v
cat <<A; cat <<'B'; cat <<-C
$v $((1+2)) `echo q` \$v
A
\$v `x`
B
		in
	C
printf '\ttab\n'
echo after
E
ok 0 '1x2y\n2\n' sh <<'E'
while read a <&3 && read b; do printf $a$b; done 3<<A <<B
1
2
A
x
y
B
echo
n=0
while read l; do n=$((n+1)); done <<A
a
b
A
echo $n
E
# a here-doc in a loop on one line is read again each time
ok 0 'a\nx 1\nx 2\ny 1\ny 2\nz\n' sh <<'E'
cat <<A; for i in 1 2; do cat <<B; done; n=0; while [ $n -lt 2 ]; do n=$((n+1)); cat <<C; done; cat <<D
a
A
x $i
B
y $n
C
z
D
E
# & in ( ), which leaves the shell's own fds as they were
ok 0 's 1\ns 2\nt\nend\n' sh <<'E'
for i in 1 2; do (cat <<X); done; (cat <<Y); echo end
s $i
X
t
Y
E
# & in ( ) or a function that ends the line
ok 0 'sub\nin\nf 1\ng\nred\nf 2\ng\nred\np\nend\n' sh <<'E'
(cat <<X)
sub
X
(cat; cat <<X >&2) <<Y 2>&1
X
in
Y
f() { cat <<X; cat <<Y; cat <&3; } 3<<Z
f $1
X
g
Y
red
Z
f 1; f 2
(cat <<X) | cat
p
X
echo end
E
# a here-doc's text inside a ( ), function or { } that starts on its line isn't part of that
ok 0 'a\nb\n6\na\np\nf 1\na\nbg\n19\n' sh <<'E'
cat <<A; (cat <<B
a
A
b
B
echo $LINENO)
cat <<A; { echo p
a
A
} | cat
f() { cat <<A; (
f $1
A
true); }; f 1
cat <<A; {
a
A
echo bg; } & wait
echo $LINENO
E
# a here-doc's text starts after the whole line, with its $(..), quotes & comment
ok 0 "a\nb it's 3\na\nx\ny\na\n" sh <<'E'
cat <<A; echo $(cat <<B
b
B
echo "it's") $((1+
2)) # don't
a
A
cat <<A; echo "`echo x
echo y`"
a
A
cat <<A # don't
a
A
E
# redirects
ok 0 'a\nb\n' sh -c 'echo a >shr; echo b >>shr; cat <shr'
bad 0 'c\n' sh -c 'set -C; echo a >shr; echo c >|shr; cat shr'
ok 0 'e\n' sh -c '{ echo e >&2; } 2>&1 >/dev/null'
ok 0 'x\n' sh -c 'exec 3>shr; echo x >&3; exec 3>&-; cat shr'
# files exec opened stay open while an fd has them
ok 0 'a\nb\n' sh -c 'echo a >shk; echo b >shl; exec 3<shk; exec 4<&3 3<&-; exec 3<shl; cat <&4; cat <&3'
ok 0 'a\n' sh -c 'echo a >shk; echo b >shl; exec 3<shk; { exec 3<&-; } 3<shl; cat <&3'
ok 0 'a\n' sh -c 'echo a >shk; { exec 3<shk; exec 4<shk 4<&-; cat <&3; } >shl; cat shl'
ok 0 'a\n' sh -c 'echo a >shk; f() { exec 3<shk; }; f; cat <&3'
ok 0 'a\n' sh -c 'echo a >shk; { exec 3<shk; } >shl; cat <&3'
ok 0 'a\n' sh -c 'echo a >shk; for i in 1 2 3; do exec 3<shk; done; cat <&3'
ok 0 'a\n' sh -c 'echo a >shk; echo b >shl; { exec 4<&3; } 3<shk; exec 5<shl; cat <&4'
ok 0 'x\na\n' sh -c 'echo a >shk; exec <shk; echo x | cat; cat'
ok 0 'b\na\n' sh -c 'echo a >shk; echo b >shl; exec 3<shk; { exec 3<shl; cat <&3; } 3<shl; cat <&3'
ok 0 'in\n' sh -c 'echo in >shr; read x <shr; echo $x'
bad 1 '' sh -c 'cat <nosuchfile'
# a name that's only set once the loop runs, one that comes to nothing, & none
ok 0 '1\n2\n' sh -c 'for i in 1 2; do echo $i >$i; done; cat 1 2'
ok 0 'a\n' sh -c 'f() { echo a >$1; }; f shr; if :; then x=shr; cat <$x; fi'
bad 1 '' sh -c 'echo a >$nosuch'
bad 1 '' sh -c 'echo a >&$nosuch'
bad 2 '' sh -c 'echo a >; echo b'
# compound commands & lists
ok 0 'b\nc\n1a\n1b\n' sh <<'E'
if false; then echo a; elif true; then echo b; else echo c; fi
case foo.c in *.h|*.d) echo h;; (*.c) echo c;; *) echo no;; esac
for i in 1 2; do for j in a b c; do [ $i = 2 ] && break 2; [ $j = c ] && continue 2; echo $i$j; done; done
E
ok 0 '1\n2\n' sh -c 'case y in y) echo 1;& z) echo 2;; *) echo 3;; esac'
ok 0 'yes\n1\n0\n' sh -c 'false && echo no || echo yes; ! true; echo $?; until true; do :; done; echo $?'
ok 0 '[]\n2\n' sh -c '(x=1; exit 2); s=$?; echo "[$x]"; echo $s'
ok 0 'A\nB\n' sh -c '{ echo a; echo b; } | tr a-z A-Z'
ok 0 '0 1\n' sh -c 'false | true; a=$?; set -o pipefail; false | true; echo $a $?'
ok 0 '7\n' sh -c '(exit 7) & wait $!; echo $?'
# functions
ok 0 'f 1 2\n3 out\n6\n' sh <<'E'
f() { echo "f $1 $#"; x=out; return 3; }
f 1 2
echo $? $x
g() if [ $1 -gt 0 ]; then g $(($1-1)); n=$((n+$1)); fi
g 3; echo $n
E
ok 0 'r\n' sh -c 'f() { echo r; } >shr; f; cat shr'
# set, & when errors end the shell
ok 1 'ok\n' sh -ec 'false || true; if false; then :; fi; ! true; echo ok; false; echo no'
bad 0 'hi\n' sh -xc 'echo hi'
ok 0 'b 1\n' sh -c 'set -- a b; shift; echo $1 $#'
bad 1 '' sh -c 'readonly r=1; r=2; echo no'
bad 0 'yes\n' sh -c 'cd /nosuchdir; echo yes'
bad 1 '' sh -c '. ./nosuchfile; echo no'
bad 0 'yes\n' sh -c 'command . ./nosuchfile; echo yes'
bad 127 '' sh -c nosuchcommand
bad 2 '' sh -c 'if true; then echo a'
bad 2 'a\n' sh <<'E'
echo a
fi
E
# the other special builtins
ok 4 'hi\nbye 4\n' sh -c 'trap '\''echo bye $?'\'' EXIT; echo hi; exit 4'
ok 0 "trap -- 'x y' TERM\n" sh -c 'trap "x y" TERM INT; trap - INT; trap'
ok 0 '3 3\n' sh -c 'eval "x=3; echo \$x" "\$x"'
printf 'echo "sourced $x"; y=2; return 5; echo no\n' >shs
ok 0 'sourced 1\n5 2\n' sh -c 'x=1; . ./shs; echo $? $y'
ok 0 '[2] [] 1\n' sh -c 'x=1; y=2; export y; x=3 sh -c "echo \"[\$y] [\$z]\"" | tr "\n" " "; echo $x'
ok 0 'unset 0\n' sh -c 'x=1; unset x; echo ${x-unset} $?'
ok 0 'replaced\n' sh -c 'exec echo replaced; echo no'
# the others that are built in
ok 0 'al b\nnow\n' sh <<'E'
alias e='echo al'
e b
alias e='echo now'
unalias e 2>/dev/null; alias f='echo now'
f
E
ok 0 '/\n/tmp\n/\n' sh -c 'cd /; pwd; cd /tmp; echo $PWD; cd -'
ok 0 'a [1] 3\nb [] 4\nr s\n' sh -c 'while getopts a:b o; do echo "$o [$OPTARG] $OPTIND"; done; shift $((OPTIND-1)); echo $*' s -a 1 -b r s
ok 0 '? z\n: a\n' sh -c 'while getopts :a:b o -z -a; do echo "$o $OPTARG"; done'
ok 0 '1 2 3:4\n' sh -c 'echo 1:2:3:4 | { IFS=: read a b c; echo "$a $b $c"; }'
ok 0 'a\\b|ab c\n' sh <<'E'
read -r x <<'A'
a\b
A
read y <<'A'
a\b \
c
A
printf '%s\n' "$x|$y"
E
ok 1 '' sh -c 'read x </dev/null'
ok 0 '0027\nu=rwx,g=rx,o=\n' sh -c 'umask 027; umask; umask -S'
ok 0 'cd\n/bin/cat\n' sh -c 'command -v cd; command -v cat'
ok 0 'f\n1\n' sh -c 'f() { echo f; }; f; command -v nosuchcommand; echo $?'
ok 0 'unlimited\n' sh -c ulimit
# as files
filt='wc -l'
ok 0 '1\n' env pwd -P

filt=
# PWD can have a symlink in it, & a sh started there keeps it, but not one that's wrong
ok 0 '/pw.l\n/pw.d\n/pw.d\n' sh -c 'mkdir pw.d; ln -s pw.d pw.l; cd pw.l; for d in "$PWD" /tmp "$PWD/."; do PWD=$d sh -c pwd; done | sed "s,.*/,/,"; cd ..; rm -r pw.d pw.l'
ok 0 'x\n' command echo x
# where commands come from
printf 'echo "$0 $# $1"\n' >shf
ok 0 'shf 2 a\n' sh shf a b
bad 127 '' sh ./nosuchscript
ok 0 '2 x\nval\n' sh -s x y <<'E'
echo $# $1
read z
val
echo $z
E
# a here-doc bigger than a pipe
awk 'BEGIN { print "v=V; wc -c <<E"; for (i = 0; i < 9000; i++) print "line $v " i; print "E" }' >shb
ok 0 '106890\n' sh shb
# $LINENO
cat >shl <<'E'
echo $LINENO

# a comment
echo $LINENO ${LINENO} $((LINENO + 1))
for i in a b; do
	echo $i $LINENO
done
f() {
	echo f $LINENO
}
f
(echo sub $LINENO
echo sub $LINENO)
echo $(echo $LINENO
echo $LINENO) $LINENO
{ echo pipe $LINENO
echo pipe $LINENO; } | cat
echo a \
	b; echo $LINENO
cat <<X
here $LINENO
X
echo $LINENO
eval 'echo eval $LINENO'
set -u -f
(echo $LINENO)
. ./shm
echo $LINENO
LINENO=100
echo $LINENO
E
printf '\necho dot $LINENO\n' >shm
ok 0 '1\n4 4 5\na 6\nb 6\nf 2\nsub 12\nsub 13\n14 15 14\npipe 16\npipe 17\na b\n19\nhere 20\n23\neval 24\n26\ndot 2\n28\n101\n' sh shl
ok 0 '1\n' env LINENO=7 sh -c 'echo $LINENO'
ok 0 '+ echo 1\n1\n' sh -c 'set -x; (echo $LINENO) 2>&1'
# times: ours, then those of the commands it ran
ok 0 '0mNs 0mNs\n0mNs 0mNs\n' sh -c 'times | sed "s/[0-9]*\.[0-9][0-9]s/Ns/g"'
ok 0 'yes\n' sh -c 'awk "BEGIN { while (i < 3000000) i++ }"; times >t.out; { read a; read u s; } <t.out; case $u in 0m0.00s) echo "no $u";; *) echo yes; esac'
# patterns go by characters, not bytes
ok 0 'one\nyes\nno\na\n' sh -c 'case é in ??) echo two;; ?) echo one;; esac; case ê in [é-ë]) echo yes;; esac; case é in [!é]) echo yes;; *) echo no;; esac; case É in [[:lower:]]) echo l;; [[:alpha:]]) echo a;; esac'
ok 0 'b b €b € €\n' sh -c 'x=€b y=€€; echo ${x#?} ${x##€} ${x%%c} ${x%?} ${y%?}'
ok 0 'ok\n' sh -c 'case "$(printf "\303")" in ?) echo ok;; esac'
ok 0 'a-b x[y lit\n' sh -c 'for i in a-b "x[y"; do case $i in a[[.-.]]b | x[y) printf "%s " "$i";; esac; done; case "[[:" in "[[:") echo lit;; esac'
# aliases can hold any part of a command, & count from the next line on
cat >alt <<'E'
alias b='{ echo' e='}' i='if true; then echo' f='fi | cat' c='cat <<\X
here
X
' n=
b 1; e
i 2; f
c
n echo 3
alias ls='echo ls' w='echo ' x='4 5'
ls; w x x
fn() { ls; }
alias ls='echo no'; fn
alias o='echo same'
alias o='echo next'; o
echo "$(o)" `o`
unalias o; case a in (a) echo $LINENO;; esac
E
ok 0 '1\n2\nhere\n3\nls\n4 5 x\nls\nsame\nnext next\n16\n' sh alt
# \ & a newline can be anywhere but in '..'
ok 0 'a 3 b\nx\\\ny\n' sh -c 'i\
f true; th\
en ec\
ho ${\
a:\
-a} $(\
(1+2)\
) b; f\
i &\
& echo '"'x\\
y'"' 2\
>\
&1'
# a subshell can trap what the shell above it ignores, but not what that was started to ignore
ok 0 'got\n' sh -c 'trap "" USR1; (trap "echo got" USR1; sh -c "kill -USR1 \$PPID"; :)'
ok 0 '' sh -c 'trap "" USR1; sh -c "trap \"echo got\" USR1; kill -USR1 \$\$"'
ok 0 'trap -- '"'echo a'"' USR1\n' sh -c 'trap "echo a" USR1; echo "$(trap)"'
ok 0 'trap -- - USR1\n' sh -c 'trap -p USR1'
# $? goes into subshells, & exit in a trap gives what it was before that
ok 3 '3\n' sh -c '(exit 3); (echo $?; exit 3); (exit)'
ok 2 '' sh -c 'trap "(exit 1); exit" EXIT; (exit 2); exit'
# a & command has nothing to read, & $(..) in a pipeline reads from the pipe
ok 0 'a\n' sh -c 'echo no | { cat & wait; }; echo a | echo $(cat)'
# words come first, then redirects, then name=value
ok 0 'none\nmade\n' sh -c 'rm -f r1; >$(echo r1) echo "$(test -f r1 || echo none)"; cat r1; a=$(test -f r3 && echo made) 3>$(echo r3) sh -c "echo \$a"'
bad 1 '' sh -c 'readonly a=1; a=2 cat; echo no'
bad 0 'unset\n' sh -c '<${x=nofile}; echo ${x-unset}'
bad 0 'on\n' sh -c '3>f echo no <&3; echo on'
ok 0 'on\n' sh -ec '{ false && true; }; echo on'
# where commands are looked for
bad 127 '' sh -c 'PATH=/none ls'
ok 0 '/bin/cat\n' sh -c 'PATH=/none; command -pv cat'
ok 0 "$PWD/./alt\n" sh -c 'command -v ./alt'
# cd
mkdir -p d1/d2
ok 0 "$PWD/d1\n" sh -c 'CDPATH=/none::/; cd d1; pwd'
bad 1 '' sh -c 'cd no/../d1 || exit 1'
bad 1 '' sh -c 'cd "" || exit 1'
ok 0 '[A] [B] [C]\n' sh -c 'echo "A-B-C - " | { IFS=" -" read a b c; echo "[$a] [$b] [$c]"; }'
ok 0 '1\n0\n' sh -c 'n=; set -- "$n""$@"; echo $#; shift; set -- "$@"; echo $#'
ok 0 '0117\n' sh -c 'umask 177; umask g=u; umask'
ok 0 '/h/a [/h] b\n' sh -c 'HOME=/h/; echo ~/a "[${x-/h}]" ${x-b}'
ok 0 '+Y echo a\na\n' sh -c 'f=XY PS4="+\${f#X} "; exec 2>&1; set -x; echo a'
