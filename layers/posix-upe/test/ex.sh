# x COMMANDS: runs them on f, a new one with five lines, then shows f
cat >x <<'X'
printf '%s\n' one two three four five >f
printf '%s\n' "$@" | ex -s f
echo "=$?"
cat f
X
F='one\ntwo\nthree\nfour\nfive\n'
ok 0 "two\n=0\n$F" sh x 2p
ok 0 "two\nthree\n=0\n$F" sh x 2,3p 'q!'
ok 0 "5\n3\n=0\n$F" sh x = '/three/='
ok 0 "     2  two\ntwo\$\n=0\n$F" sh x '2#' 2l
ok 0 "one\ntwo\none\ntwo\n=0\n$F" sh x '1|2p' 1p '+p'
ok 0 '=0\none\ntwo\nthr33\nfour\nfive\n' sh x '3s/e/3/g' wq
ok 0 '=0\none\nTWO x\nthree\nfour\nfive\n' sh x '2s/.*/\U&\E x/' x
ok 0 '=0\nOne\nTwo\nThree\nFour\nFive\n' sh x '%s/^./\u&/' x
ok 0 '=0\nne\ntwo\nthree\nfur\nfive\n' sh x '1s/o//' '4&' x
ok 0 '=0\none\ntw\n0\nthree\nfour\nfive\n' sh x '2s/o/\
0/' x
ok 0 '=0\none\nfour\nfive\n' sh x 2,3d x
ok 0 '=0\nthree\none\ntwo\nfour\nfive\n' sh x '3m0' x
ok 0 '=0\none\ntwo\nthree\nfour\nfive\none\ntwo\n' sh x '1,2t$' x
ok 0 '=0\nzero\none\nnew\nlast\nfour\nfive\n' sh x 1i zero . '3,4c' new last . x
ok 0 '=0\none two\nthree\nfourfive\n' sh x 1j '3j!' x
ok 0 "=0\n$F" sh x 2d u x
ok 0 '=0\ntwo\none\nthree\nfour\nfive\ntwo\n' sh x '2d a' '0pu a' '$pu a' x
ok 0 '=0\none\ntwo\nthree\nfour\nfive\none\ntwo\n' sh x '1ya q' '2ya Q' '$pu q' x
ok 0 '=0\none\n\tthree\n        four\nfive\n' sh x '2d' '2>' 'set ts=16' '3>' x
ok 0 '=0\n  one\none\ntwo\nthree\nfour\nfive\n' sh x 'set sw=2' '1t0' '1>>' '1<' x
ok 0 "two\nfour\n=0\n$F" sh x 'g/^t[^h]\|^fo/p'
ok 0 "two\nthree\n=0\n$F" sh x 'g/^t/p'
ok 0 "one\nfour\nfive\n=0\n$F" sh x 'v/^t/p'
ok 0 '=0\none\nfour\nfive\n' sh x 'g/^t/d' x
ok 0 '=0\none\n-two\n+\n-three\n+\nfour\nfive\n' sh x 'g/^t/s/^/-/\
a\
+' x
ok 0 '=0\nfive\nfour\nthree\ntwo\none\n' sh x 'g/^/m0' x
ok 0 'two\n=0\none\ntwo\nthree\nfour\nfive\nfive\n' sh x '2ka' "\$t\$" "'a" x
ok 0 '=0\none\nfive\nfour\nthree\ntwo\n' sh x '2,5!sort' x
ok 0 "hi\n=0\n$F" sh x '!echo hi'
ok 0 '=0\none\nhi\ntwo\nthree\nfour\nfive\n' sh x '1r !echo hi' x
ok 0 "one\n=0\n$F" sh x '1w !cat'
bad 0 "=1\n$F" sh x 'nosuch' x
bad 0 "=1\n$F" sh x '9p'
bad 0 "=1\n$F" sh x 1d q
ok 0 "noautoindent\nshiftwidth=3\nautoindent\nshiftwidth=3\n=0\n$F" sh x 'set ai? sw=3' 'set sw' 'set ai' 'set ai? sw?'
ok 0 "three\n=0\n$F" sh x 'set ic' '/THREE/p'
ok 0 "two\n=0\n$F" sh x '/\<two\>/p'
ok 0 'one\n=0\none\ntwo\nthree\n2.!\nfour\nfive\n' sh x 'set nomagic' '3a' '2.' . '1' '/2./s/$/!/' x
ok 0 "=0\nand\none\ntwo\nthree\nfour\nfive\n" sh x 'ab x y' 'unab x' 1i and . x
# what's kept from one command to the next
ok 0 "a\none\ntwo\necho a\na\necho a b\na b\n=0\n$F" sh x '!echo a' /o/ // '!!' '!! b'
ok 0 "four\none\n=0\n0one\ntwwo\nthree\nf0our\nfive\n" sh x '2s/w/&&/' /o/ '4s//0&/' // '1s/o/~/' x
printf 'a\nb\n' >g
printf 'c\n' >h
ok 0 '[g] h\nb\na\nc\ng [h]\nc\n' sh -c 'printf "n! g h\nar\n/b/\n/a/\ne! h\n1p\nn\nar\n1p\n" | ex -s f'
ok 0 'a\nc\na\n' sh -c 'printf "1p\nn\n1p\nrew\n1p\n" | ex -s g h'
ok 0 'c\nb\n' sh -c 'printf "e h\np\ne #\n\$p\n" | ex -s g'
ok 0 'b\nb\n' sh -c 'printf "p\n" | ex -s -c 2 g'
ok 0 'a\nb\nc\n' sh -c 'printf "w! ex.i\n1,\$w! ex.i\n1w>>ex.i\n" | ex -s g; printf "r h\nw\n" | ex -s g; cat g'
printf 'main\tg\t/^c$/\n' >tags
ok 0 'c\n' sh -c 'printf "p\n" | ex -s -t main'
ok 0 'c\n' sh -c 'printf "ta main\n" | ex -s h'
# -s leaves EXINIT out
ok 0 'x\n' sh -c 'printf "p\nq!\n" | EXINIT="set nu" ex -s -c "s/.*/x/" h'
ok 0 '     1  c\n' sh -c 'printf "p\nq!\n" | EXINIT="set nu" ex h | tail -n 1'
ok 0 '1 c\n' sh -c 'printf "1s/c/1 c/\np\n" >s; printf "so s\nq!\n" | ex -s h'
ok 0 '"new" new file\n"new" 1 lines, 2 characters\n' sh -c 'printf "a\nx\n.\nw\nq\n" | ex new'
ok 0 'saved\n' sh -c 'printf "a\nsaved\n.\npre\nq!\n" | EXINIT= ex -s lost; printf "p\nq!\n" | ex -s -r lost'
# with no file
ok 0 '' sh -c 'printf "q\n" | ex -s'
ok 0 'a\n' sh -c 'printf "a\na\n.\nw nofile\nq\n" | ex -s; cat nofile'
bad 1 '' vi g </dev/null
# preserve says so by mail
ok 0 'Subject: lost2 was saved\nTo get it back: ex -r lost2\n' sh -c 'export MAIL=$PWD/lostmail; printf "set directory=.\na\nsaved\n.\npre\nq!\n" | EXINIT= ex -s lost2; grep "^Subj\|^To get" lostmail'
