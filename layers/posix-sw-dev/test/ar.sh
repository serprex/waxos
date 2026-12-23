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
# more names over 15 bytes, & bodies of odd length
printf 'abc' >another_quite_long_name.o
ok 0 '' ar -rc m.a a_very_long_name_indeed.o another_quite_long_name.o one.o
ok 0 'xabcnew\n' ar -p m.a
ok 0 'a_very_long_name_indeed.o\nanother_quite_long_name.o\none.o\n' ar -t m.a
# the time it's given, where the file has another
ok 0 '' env SOURCE_DATE_EPOCH=86400 ar -rc e.a one.o
filt="sed 's/.* 4 //'"
ok 0 'Jan  2 00:00 1970 one.o\n' ar -tv e.a
# & nobody's uid & gid
filt="cut -d ' ' -f 2"
ok 0 '0/0\n' ar -tv e.a
filt=
# -u only takes a newer file
touch -d 2020-01-01T00:00:00 one.o; printf 'q\n' >two.o; touch -d 2020-01-01T00:00:00 two.o
ok 0 '' ar -rc u.a one.o two.o
printf 'old\n' >one.o; touch -d 2019-01-01T00:00:00 one.o
printf 'newer\n' >two.o
ok 0 '' ar -ru u.a one.o two.o
ok 0 'new\nnewer\n' ar -p u.a
ok 0 '' ar -xo u.a one.o
ok 0 'new\n' cat one.o
# -C leaves a file that's there
printf 'mine\n' >one.o
ok 0 '' ar -xC u.a one.o
ok 0 'mine\n' cat one.o
ok 0 '' ar -qc u.a one.o
ok 0 'one.o\ntwo.o\none.o\n' ar -t u.a
# cut short
head -c 100 u.a >cut.a
bad 1 '' ar -t cut.a
bad 1 '' ar -m -a nosuch u.a one.o
