# make with s-files
unset CC CFLAGS LDFLAGS GET GFLAGS
mkdir SCCS
printf 'int main(void) { return 0; }\n' >m1.c
ok 0 '\nm1.c:\n1.1\n1 lines\n' sh -c 'sccs create m1.c 2>/dev/null'
rm m1.c
printf 'all: note\nnote: src.txt\n\tcat src.txt >note\n' >mk
printf 'one\n' >src.txt
ok 0 '1.1\n1 lines\n' sh -c 'sccs create src.txt 2>/dev/null | tail -n 2'
rm src.txt
ok 0 'sccs  get -s src.txt\ncat src.txt >note\n' sh -c 'make -f mk 2>/dev/null'
ok 0 'make: all is up to date\n' make -f mk
# a newer s-file is got again
ok 0 '' sh -c 'sccs edit src.txt >/dev/null && echo two >>src.txt && sccs delta -y src.txt >/dev/null 2>&1 && sccs get src.txt >/dev/null 2>&1; touch -t 200001010000 src.txt note'
ok 0 'one\ntwo\n' sh -c 'make -f mk >/dev/null 2>&1; cat note'
# but not over one that can be written
chmod 644 src.txt
echo mine >src.txt
touch -t 200001010000 src.txt
ok 0 'make: all is up to date\n' make -f mk
# other commands
printf '.SCCS_GET:\n\t@echo getting $@; get -s SCCS/s.$@\nsrc.txt:\n' >mk2
rm -f src.txt
ok 0 'getting src.txt\n' sh -c 'make -f mk2 src.txt 2>/dev/null'
# through an inference rule
ok 0 'sccs  get -s m1.c\nc17 -O 1 -c m1.c\n' sh -c 'make -f mk m1.o 2>/dev/null'
# .c~ is an s-file here
mv SCCS/s.m1.c .
rm -f m1.c m1.o
ok 0 'get  -p s.m1.c > m1.c\nc17 -O 1 -c m1.c\n' sh -c 'make -f mk m1.o 2>/dev/null'
printf '#!/bin/sh\necho hi\n' >hi.sh
ok 0 '' sh -c 'admin -ihi.sh s.hi.sh 2>/dev/null; rm hi.sh; make -s -f mk hi 2>/dev/null'
ok 0 'hi\n' ./hi
# a makefile, & PROJECTDIR
rm -rf x
printf 'x:\n\t@echo from sccs\n' >makefile
ok 0 'from sccs\n' sh -c 'admin -imakefile s.makefile 2>/dev/null; rm makefile; make 2>/dev/null | tail -n 1'
rm -f makefile s.makefile src.txt
mkdir pd
mv SCCS pd
bad 2 '' make -f mk src.txt
ok 0 'sccs  get -s src.txt\n' sh -c 'PROJECTDIR=$PWD/pd make -f mk src.txt 2>/dev/null'
rm -f src.txt
ok 0 'sccs  get -s src.txt\n' sh -c 'PROJECTDIR=pd make -f mk src.txt 2>/dev/null'
