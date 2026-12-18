printf '1\n2\n3\n4\n5\n6\n7\n8\n' >p1
printf '1\n2\nx\n4\n5\n6\n7\n8\ny\n' >p2
printf -- '--- a/p1\n+++ b/p1\n@@ -2,3 +2,3 @@\n 2\n-3\n+x\n 4\n@@ -8 +8,2 @@\n 8\n+y\n' >u.diff
cp p1 t1
ok 0 '' patch -b t1 <u.diff
ok 0 '' cmp t1 p2
ok 0 '' cmp t1.orig p1
ok 0 '' patch -R -i u.diff t1
ok 0 '' cmp t1 p1
# lines moved down by 2: found by looking near
printf 'a\nb\n1\n2\n3\n4\n5\n6\n7\n8\n' >p1
ok 0 '' patch -p1 <u.diff
ok 0 'a\nb\n1\n2\nx\n4\n5\n6\n7\n8\ny\n' cat p1
printf '3c3\n< 3\n---\n> x\n' >n.diff
printf '1\n2\n3\n' >t2
ok 0 '' patch t2 <n.diff
ok 0 '1\n2\nx\n' cat t2
printf '3c\nz\n.\n1d\n' >e.diff
ok 0 '' patch -e t2 <e.diff
ok 0 '2\nz\n' cat t2
printf '2\nz\n' >t3
printf '1c1\n< 2\n---\n> q\n' >n2.diff
ok 0 '' patch -D NEW t3 <n2.diff
ok 0 '#ifdef NEW\nq\n#else\n2\n#endif\nz\n' cat t3
printf '1\n2\n3\n' >t4
printf '1c1\n< 9\n---\n> q\n' >n3.diff
bad 1 '' patch t4 <n3.diff
ok 0 '1c1\n< 9\n---\n> q\n' cat t4.rej
bad 2 '' patch t4 </dev/null
