# gencat. What's in a catalog is ours, see user/gencat; libc's catgets reads it
cat >a.msg <<'X'
$ a comment
1 one
2  two\t\101\\
$set 3 the third
$quote "
1 "quoted  "
2 ""
3 goes \
on
4 back\nslash\q
$quote
5 "as is"
X
ok 0 '' gencat c a.msg
ok 0 'waxcat 1\n1 1 one\n1 2  two\tA\\\\\n3 1 quoted  \n3 2 \n3 3 goes on\n3 4 back\\nslashq\n3 5 "as is"\n' cat c
ok 0 'waxcat 1\n1 1 one\n' sh -c 'echo 1 one | gencat - -'
# merging
printf '2\n1 uno\n3 \n$delset 3\n$set 3\n9 nine\\\\n\n' >b.msg
ok 0 'waxcat 1\n1 1 uno\n1 3 \n3 9 nine\\\\n\n' sh -c 'gencat c b.msg; cat c'
ok 0 'waxcat 1\n1 1 uno\n1 3 \n3 9 nine\\\\n\n' sh -c 'gencat c /dev/null; cat c'
bad 1 '' sh -c 'echo "\$set 0" | gencat c -'
bad 1 '' sh -c 'echo "99999 x" | gencat c -'
bad 1 '' sh -c 'echo "\$what" | gencat c -'
bad 1 '' gencat c nosuch
bad 1 '' sh -c 'echo x >no; gencat no a.msg'
ok 0 'x\n' cat no
bad 2 '' gencat c
