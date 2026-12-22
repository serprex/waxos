export DATE_NOW=1000000000
# keywords
printf '%%M%% %%I%% %%R%% %%L%% %%B%%%%S%% %%D%% %%H%% %%T%%\n%%E%% %%G%% %%U%% %%Y%% %%F%% %%Q%% %%C%%\n%%Z%%|%%W%%|%%A%%\n%%X%% 100%% %%m%%\n' >k
ok 0 '' admin -ik -ftc -fqtext -fmmod s.k
export DATE_NOW=1100000000
ok 0 'mod 1.1 1 1  04/11/09 11/09/04 11:33:20\n01/09/09 09/09/01 01:46:40 c s.k text 2\n@(#)|@(#)mod\t1.1|@(#)cmod1.1@(#)\n%%X%% 100%% %%m%%\n' get -sp s.k
ok 0 'date and time created 01/09/09 01:46:40 by root\n' sh -c 'sed -n "s/^.c //p" s.k'
ok 0 '4\n' sh -c 'get -spk s.k | cmp - k && get -spk s.k | wc -l | tr -d " "'
# none is only a warning, until the i flag
printf 'x\n' >n
bad 0 '' admin -in s.n
bad 1 '' admin -in -fi s.n2
ok 1 '' test -e s.n2
bad 1 '' admin -in s.n
ok 0 '' admin -fi s.n
rm -f n
bad 1 '1.1\n' get s.n
rm -f n
# without text, from stdin, & other first SIDs
ok 0 '' admin -n s.e1 s.e2
ok 0 '1.1\n0 lines\n' sh -c 'get s.e1 2>/dev/null'
printf '%%I%%\n' | ok 0 '' admin -i -r3 s.e3
ok 0 '3.1\n' get -sp s.e3
bad 2 '' admin -i -r1.2.1.1 s.e4
bad 2 '' admin -r2 s.e3
bad 1 '' admin -n nodot
# the sum
ok 0 '' admin -h s.k s.n
chmod 644 s.e2
echo extra >>s.e2
bad 1 '' admin -h s.e2
bad 1 '' get s.e2
ok 0 '' admin -z s.e2
ok 0 '' admin -h s.e2
# descriptive text
printf 'about\nthis\n' >t
ok 0 '' admin -tt s.k
ok 0 'about\nthis\n\n' prs -d:FD: s.k
ok 0 '' admin -t s.k
ok 0 'none\n\n' prs -d:FD: s.k
# who may, floors, ceilings & locks
ok 0 '' admin -abob s.k
bad 1 '1.1\n' sh -c 'get -g s.k; get -eg s.k'
ok 0 '' admin -a0 s.k
ok 0 '1.1\nnew delta 1.2\n' get -eg s.k
ok 0 '1.2\n' unget s.k
ok 0 '' admin -a!root s.k
bad 1 '' get -eg s.k
ok 0 '' admin -e!root -ebob -e0 s.k
ok 0 '' admin -ff2 s.k
bad 1 '' get -eg s.k
ok 0 '' admin -df -fc3 s.k
bad 1 '' get -egr4 s.k
ok 0 '' admin -dc -fl1,3 s.k
bad 1 '' get -eg s.k
bad 1 '' get -egr3 s.k
ok 0 '' admin -dl1 s.k
ok 0 '1.1\nnew delta 1.2\n' get -eg s.k
# joint edits
bad 1 '' get -eg s.k
ok 0 '' admin -fj s.k
ok 0 '1.1\nnew delta 1.1.1.1\n' get -eg s.k
bad 1 '' unget s.k
ok 0 '1.1.1.1\n' unget -r1.1.1.1 s.k
ok 0 '1.2\n' unget s.k
bad 2 '' admin -fz s.k
bad 2 '' admin -fc99999 s.k
# a default SID, null deltas & a validation program
ok 0 '' admin -fn -dj -dl s.k
ok 0 '1.1\nnew delta 4.1\n4 lines\n' get -er4 s.k
echo more >>k
ok 0 '4.1\n1 inserted\n0 deleted\n4 unchanged\n' delta -yx s.k
ok 0 '4.1 3.1 2.1 1.1 \n' sh -c 'prs -e -r -d:I: s.k | tr "\\n" " "; echo'
ok 0 '4\n' sh -c 'get -spk -r3 s.k | wc -l | tr -d " "'
ok 0 '' admin -fd2.1 s.k
ok 0 '2.1\n' get -g s.k
printf '#!/bin/sh\n[ "$1" = mod ] && [ "$2" = 77 ]\n' >valid
chmod +x valid
ok 0 '' admin -dd -fv./valid s.k
ok 0 '4.1\nnew delta 4.2\n' get -eg s.k
get=$tmp
bad 1 '' sh -c 'get -spk s.k >k; delta -m12 -yy s.k'
ok 0 '4.2\n0 inserted\n0 deleted\n5 unchanged\n' sh -c 'get -spk s.k >k; printf "77\nthe \\\\\nreason\n" | delta s.k'
ok 0 '77\n|the \nreason\n\n' prs -r '-d:MR:|:C:' s.k
