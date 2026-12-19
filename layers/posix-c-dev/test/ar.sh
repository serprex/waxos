printf 'one\n' >one.o; printf 'two two\n' >two.o; printf 'x' >a_very_long_name_indeed.o
bad 0 '' ar -r l.a one.o two.o
ok 0 '' ar -rc l.a a_very_long_name_indeed.o
ok 0 'one.o\ntwo.o\na_very_long_name_indeed.o\n' ar -t l.a
ok 0 'two two\nx' ar -p l.a two.o a_very_long_name_indeed.o
ok 0 '' ar -m -b one.o l.a a_very_long_name_indeed.o
ok 0 'a_very_long_name_indeed.o\none.o\ntwo.o\n' ar -t l.a
printf 'new\n' >one.o
ok 0 'r - one.o\n' ar -rv l.a one.o
ok 0 'new\n' ar -p l.a one.o
ok 0 'd - two.o\n' ar -dv l.a two.o
ok 0 'a_very_long_name_indeed.o\none.o\n' ar t l.a
bad 1 'one.o\n' ar -t l.a one.o nosuch
ok 0 'a - two.o\n' ar -rv -a one.o l.a two.o
rm one.o two.o
ok 0 '' ar -x l.a one.o
ok 0 'new\n' cat one.o
ok 1 '' test -f two.o
bad 1 '' ar -t nosuch.a
bad 1 '' ar -t one.o
bad 2 '' ar l.a
