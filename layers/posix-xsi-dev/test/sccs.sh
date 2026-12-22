# the front end
export DATE_NOW=1000000000

printf '%%I%%\nint x;\n' >a.c
printf '%%I%%\n' >b.c
ok 0 '\na.c:\n1.1\n2 lines\n\nb.c:\n1.1\n1 lines\n' sccs create a.c b.c
ok 0 '1.1\nint x;\n' cat a.c
ok 0 '%%I%%\nint x;\n' cat ,a.c
ok 0 'Nothing is being edited\n' sccs info
ok 0 '' sccs check
ok 0 '1.1\nnew delta 1.2\n2 lines\n' sccs edit a.c
ok 0 'a.c: being edited: 1.1 1.2 root 01/09/09 01:46:40\n' sccs info
ok 1 'a.c: being edited: 1.1 1.2 root 01/09/09 01:46:40\n' sccs check
ok 0 'a.c\n' sccs tell -uroot
ok 0 '' sccs tell -u bob
printf 'int y;\n' >>a.c
ok 0 '\n------- a.c -------\n2a3\n> int y;\n' sccs diffs a.c
ok 0 '+ int y;\n' sh -c 'sccs diffs -C a.c | grep "^[+] "'
ok 0 '' sccs clean
ok 0 'a.c\n' sh -c 'ls [ab].c'
ok 0 '1.2\n1 inserted\n0 deleted\n2 unchanged\n1.2\n3 lines\n' sccs delget -ymore a.c
ok 0 '1.2\nint x;\nint y;\n' cat a.c
ok 0 '1.2\nnew delta 1.3\n3 lines\n' sccs edit a.c
ok 0 '1.3\n0 inserted\n0 deleted\n3 unchanged\n1.3\nnew delta 1.4\n3 lines\n' sccs deledit -y a.c
ok 0 '1.4\n' sccs unedit a.c
ok 0 '1.3\nnew delta 1.4\n3 lines\n' sccs edit -r 1.3 a.c
ok 0 '1.4\n' sccs unedit -r1.4 a.c
# fix takes the last one away & has it edited again
ok 0 '1.3\n3 lines\n1.2\nnew delta 1.3\n' sccs fix -r1.3 a.c
ok 0 '%%I%%\nint x;\nint y;\n' cat a.c
ok 0 '1.3\n1 inserted\n0 deleted\n3 unchanged\n' sh -c 'echo z >>a.c; sccs delta -yz a.c'
ok 0 '1.3\n' sccs prs -d:I: a.c
ok 0 '' sccs val -r 1.3 a.c
mkdir proj; mv SCCS proj; rm -f a.c b.c
ok 0 '1.3\n4 lines\n' sccs -d proj get a.c
ok 0 '1.3\n' sh -c 'PROJECTDIR=$PWD/proj sccs get -p a.c 2>/dev/null | head -n 1'
mkdir -p tree/a/y
mv proj/SCCS/s.b.c tree/a/y/
ok 0 '1.1\n1 lines\n' sccs -d tree -p y get a/b.c
bad 2 '' sccs
bad 2 '' sccs nosuch
