printf 'a b\nc\n' | ok 0 'a b c\n' xargs
printf 'a b\nc\n' | ok 0 'x a b c\n' xargs echo x
printf 'a b c d e\n' | ok 0 'a b\nc d\ne\n' xargs -n 2
printf 'a b\nc\nd e\n' | ok 0 'a b\nc\nd e\n' xargs -L 1
printf 'a \nb\nc\n' | ok 0 'a b\nc\n' xargs -L 1
printf "'a b' \"c d\" e\\\\ f\n" | ok 0 'a b|c d|e f|' xargs printf '%s|'
printf 'a\nSTOP\nb\n' | ok 0 'a\n' xargs -E STOP
printf '  one\ntwo 2\n' | ok 0 '[one]\n[two 2]\n' xargs -I X echo '[X]'
printf 'a\0b c\0' | ok 0 'a|b c|' xargs -0 printf '%s|'
printf '' | ok 0 '\n' xargs
printf '' | ok 0 '' xargs -r
printf 'a b\n' | bad 0 'a b\n' xargs -t
printf 'a\n' | ok 123 '' xargs false
printf 'a\n' | bad 127 '' xargs nosuchcmd
printf "'a\n" | bad 1 '' xargs
printf 'a b c d e\n' | ok 0 'a\nb\nc\nd\ne\n' sh -c 'xargs -n 1 -P 3 | sort'
# each waits for a file that the next one makes, so they have to run at once
cat >pair <<'X'
>$1.here
i=0
while [ ! -f $2.here ]; do
	i=$((i + 1))
	[ $i -lt 100 ] || exit 1
	sleep 0.1
done
X
printf 'a b b a\n' | ok 0 '' xargs -n 2 -P 2 sh pair
# it waits for all of them, whatever they gave
printf '0.3 0 0.2 1 0 0\n' | ok 123 'done\ndone\ndone\n' xargs -n 2 -P 8 sh -c 'sleep $0; echo done; exit $1'
printf '0.5 0 0 255\n' | bad 124 'done\n' xargs -n 2 -P 2 sh -c 'sleep $0; [ $1 = 0 ] && echo done; exit $1'
printf "0.5\n'a\n" | bad 1 'done\n' xargs -n 1 -P 2 sh -c 'sleep $0; echo done'
# not for one that was there before it
printf 'a\n' | ok 0 'a\n' sh -c 'sleep 0 & exec xargs -P 2'
printf 'a\n' | bad 2 '' xargs -P 0
