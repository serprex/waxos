# lib/bre.wa & base/ere.wa, through /test/retest, which writes start,end of the match & each group
re=$root/test/retest
# BRE
ok 0 '1,3\n' $re 'b*c' abc
ok 0 '0,3 1,2\n' $re 'a\(.\)c' abc
ok 0 '1,3\n' $re '*a' 'b*a'
ok 0 '0,2 0,2\n' $re '\(*a\)' '*a'
ok 0 '0,2\n' $re '^*a' '*a'
ok 0 '0,3\n' $re 'a^b' 'a^b'
ok 0 '0,3\n' $re 'a$b' 'a$b'
ok 0 '0,3\n' $re 'a+?' 'a+?'
ok 0 '1,4\n' $re 'a\{2,3\}' baaaa
ok 1 '' $re 'a\{3\}' aa
ok 0 '0,1\n' $re 'a\|b' b
# back-references
ok 0 '0,5 0,2\n' $re '^\(.*\)\n\1$' 'ab
ab'
ok 1 '' $re '^\(.*\)-\1$' ab-ac
ok 0 '1,6 1,3\n' $re '\(a*\)b\1' xaabaac
ok 0 '2,6 2,3 3,4\n' $re '\(.\)\(.\)\2\1' xyabba
ok 0 '0,4 2,3\n' $re '\(.\)*\1' abcc
ok 0 '0,4 0,2\n' $re -i '\(ab\)\1' aBAb
ok 0 '0,6 0,2 4,6\n' $re -E '(a|ab)(\1)*$' ababab
bad 2 '' $re '\1\(a\)' aa
bad 2 '' $re '\(a\1\)' aa
# brackets
ok 0 '0,2\n' $re '[]a]*' 'a]b'
ok 0 '2,3\n' $re '[^]a]' 'a]b'
ok 0 '0,3\n' $re '[a-]*' 'a-a'
ok 0 '1,2\n' $re '[\n]' 'a\'
ok 0 '1,4\n' $re '[[:digit:][:upper:]]*$' a1B2
ok 0 '0,3\n' $re '[[.-.][=a=]b]*' 'a-bc'
ok 0 '0,3\n' $re -i '[a-b]*' aBAc
ok 1 '' $re -i '[^a]' aA
# the longest, then each group from the left
ok 0 '0,4 0,2 2,3 3,4\n' $re -E '(a|ab)(c|bcd)(d*)' abcd
ok 0 '0,3 0,3 -\n' $re -E '(abc)|(ab)' abc
ok 0 '0,3\n' $re -E 'a|ab|abc' abc
ok 0 '0,2 1,2 - 1,2\n' $re -E '((a)|(b))*' ab
ok 0 '0,3 0,0 0,3\n' $re -E '(x*)(a*)' aaa
ok 0 '0,2 0,2 2,2\n' $re -E '(a*)(a*)' aa
ok 0 '0,0 0,0\n' $re -E '(a*)*' b
ok 0 '0,2 2,2\n' $re -E '(a|b?){3}' ab
ok 0 '0,1 0,1\n' $re -E '(^a)+' aaa
# ERE
ok 0 '0,3\n' $re -E 'a{x' 'a{x'
ok 0 '0,2\n' $re -E 'a)' 'a)'
ok 0 '0,0\n' $re -E '' abc
ok 0 '0,2 0,1\n' $re -E '(|a)b' ab
# lazy repeats
ok 0 '0,3\n' $re -E '.*?c' 'abc abc'
ok 0 '1,4\n' $re -E 'a.*?b' xaXbXb
ok 0 '0,3 0,1 1,3\n' $re -E '(a+?)(a*)' aaa
ok 0 '0,2\n' $re -E 'a{2,3}?' aaaa
ok 0 '0,5\n' $re -xE 'a.*?b' aXbXb
ok 0 '0,4 0,1 1,3\n' $re -E '(.)(.*?)\1' abcacb
# rexec's flags & from
ok 1 '' $re -f 1 '^b' ab
ok 0 '2,3\n' $re -f 2 b bbb
ok 1 '' $re -a b ab
ok 0 '0,2\n' $re -x 'a\|ab' ab
ok 1 '' $re -x 'a*' aab
ok 0 '' $re -t 'c' abc
for r in '\(' '\)' '[a' '[[:foo:]]' '[b-a]' 'a\{2' 'a\{3,2\}' 'a\' '\{1\}'; do bad 2 '' $re "$r" a; done
for r in '(a' 'a{3,2}' 'a{1,99999}' '((a{200}){200}){9}'; do bad 2 '' $re -E "$r" a; done
# a match far along, looked for 16 bytes at a time
ok 0 '40,41\n' $re '[ax]' ----------------------------------------a
ok 0 '33,35\n' $re é ---------------------------------é-----
# many places to start
alts=a
while [ ${#alts} -lt 240 ]; do alts="z|$alts"; done
ok 0 '20,21\n' $re -E "$alts" --------------------a---
# characters that take more than a byte
ok 0 '0,2\n' $re '.' é
ok 0 '1,10 7,10\n' $re -E '(.){3}$' 'a€€€'
ok 1 '' $re '^.$' éé
ok 0 '1,5\n' $re 'é*$' aéé
ok 0 '0,2\n' $re '[é-ë]' ê
ok 1 '' $re '[é-ë]' è
ok 0 '1,3\n' $re '[^a]' aéb
ok 1 '' $re '[^é]' é
ok 0 '0,2\n' $re '[[.é.]]' é
ok 0 '1,3\n' $re '[[:alpha:]]$' '1é'
ok 1 '' $re '[[:digit:]]' é
ok 0 '0,6\n' $re -i 'éÀ[ж]' 'ÉàЖ'
ok 1 '' $re -i '[^é]' É
ok 0 '1,9 1,3 3,5\n' $re -iE '(.)(é)\1\2$' 'aàÉÀé'
ok 0 '0,5 0,2 2,5\n' $re -E '(.)(.*)' é€
ok 0 '0,2 0,2 2,2\n' $re -E '(.+?)(.*?)' éé
ok 0 '2,3\n' $re -E 'b+' éb
ok 1 '' $re -a '[^x]é' é
# RE_NEWLINE & RE_BYTES
ok 0 '2,3\n' $re -n '^b$' 'a
b
c'
ok 0 '0,1\n' $re -nE '.*' 'a
b'
ok 0 '0,1\n' $re -n '[^b]*' 'a
b'
ok 0 '0,4\n' $re '[^b]*' 'a
éb'
ok 0 '0,1\n' $re -b '.' é
ok 0 '0,2\n' $re -b 'é' é
