printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n' >d1
printf '1\n2\nx\n4\n5\n6\n7\n8\n10\ny\n' >d2
ok 0 '' diff d1 d1
ok 1 '3c3\n< 3\n---\n> x\n9d8\n< 9\n10a10\n> y\n' diff d1 d2
ok 1 '10a\ny\n.\n9d\n3c\nx\n.\n' diff -e d1 d2
ok 1 'c3\nx\n.\nd9\na10\ny\n.\n' diff -f d1 d2
x touch -d 1970-01-01T00:00:00Z d1
x touch -d 2001-02-03T04:05:06Z d2
ok 1 '--- d1\t1970-01-01 00:00:00.000000000 +0000\n+++ d2\t2001-02-03 04:05:06.000000000 +0000\n@@ -2,3 +2,3 @@\n 2\n-3\n+x\n 4\n@@ -8,3 +8,3 @@\n 8\n-9\n 10\n+y\n' diff -U 1 d1 d2
ok 1 '*** d1 Thu Jan  1 00:00:00 1970\n--- d2 Sat Feb  3 04:05:06 2001\n***************\n*** 3 ****\n! 3\n--- 3 ----\n! x\n***************\n*** 9 ****\n- 9\n--- 8 ----\n***************\n*** 10 ****\n--- 10 ----\n+ y\n' diff -C 0 d1 d2
printf 'a  b \n' >b1
printf 'a b\n' >b2
ok 0 '' diff -b b1 b2
ok 1 '1c1\n< a  b \n---\n> a b\n' diff b1 b2
bad 2 '' diff d1 nonexist
printf '1\n a\tb\n' >b3; printf 'q\n a b\t\n' >b4
printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n10\ny' >d3
: >b0; printf 'a\n.\nb\n' >b5
printf 'a\nb\nc\nd\n' >s1; printf 'a\nb\nc\nb\nc\nd\n' >s2
ok 1 '1c1\n< 1\n---\n> q\n' diff -b b3 b4
ok 1 '10a11\n> y\n\\ No newline at end of file\n' diff d1 d3
# for ed, a line that's just a . goes in as .. & is changed after
ok 1 '0a\na\n..\n.\ns/.//\na\nb\n.\n' diff -e b0 b5
# a change that could go in two places goes as far down as it can
ok 1 '3a4,5\n> b\n> c\n' diff s1 s2
ok 1 '3c3\n< 3\n---\n> x\n9d8\n< 9\n10a10\n> y\n' diff d1 - <d2
mkdir -p dA/sub dB/sub dA/a
echo 1 >dA/f; echo 2 >dB/f; echo 1 >dA/same; echo 1 >dB/same; echo 1 >dB/z
echo 1 >dA/sub/g; echo 2 >dB/sub/g; printf 'a\0b' >dA/bin; printf 'a\0c' >dB/bin
ok 1 'Only in dA: a\nBinary files dA/bin and dB/bin differ\ndiff dA/f dB/f\n1c1\n< 1\n---\n> 2\nCommon subdirectories: dA/sub and dB/sub\nOnly in dB: z\n' diff dA dB
ok 1 'Only in dA: a\nBinary files dA/bin and dB/bin differ\ndiff -r -e dA/f dB/f\n1c\n2\n.\ndiff -r -e dA/sub/g dB/sub/g\n1c\n2\n.\nOnly in dB: z\n' diff -r -e dA dB
ok 1 '1c1\n< 1\n---\n> 2\n' diff dA/f dB
ok 1 '1c1\n< 1\n---\n> 2\n' diff dA dB/f
ok 0 '' diff -r dA dA
mkdir dC dD; ln -s . dC/l; ln -s . dD/l
bad 2 '' diff -r dC dD
bad 2 '' diff - dA </dev/null
bad 2 '' diff d1
