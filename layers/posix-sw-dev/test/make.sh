# not out, err or want, which the tests' own files are named. The counts go back at the end
mkdir mk; cd mk
at() { touch -d "2020-01-01T00:00:0$1" "$2"; }
mf() { sed 's/^>/	/' >makefile; }

# out of date, up to date & missing
mf <<'X'
.POSIX:
# a comment
prod: in1 in2 ; echo first
># not for make
>echo $@ from $^, newer: $?

>cat in1 in2 >$@
in2:
>@echo making $@; echo 2 >in2
X
echo 1 >in1
ok 0 'making in2\necho first\nfirst\n# not for make\necho prod from in1 in2, newer: in1 in2\nprod from in1 in2, newer: in1 in2\ncat in1 in2 >prod\n' make
ok 0 '1\n2\n' cat prod
ok 0 'make: prod is up to date\n' make
at 3 in1; at 2 in2; at 2 prod
ok 0 'cat in1 in2 >prod\n' sh -c 'make | tail -n 1'
# the same age is up to date
at 2 in1; at 2 in2; at 2 prod
ok 0 'make: prod is up to date\n' make prod
at 3 in1
ok 0 '' make -s in1
ok 1 '' make -q
at 1 in1; at 1 in2
ok 0 '' make -q
at 3 in1
ok 0 'echo first\n# not for make\necho prod from in1 in2, newer: in1\ncat in1 in2 >prod\n' make -n
ok 0 'touch prod\n' make -t
ok 0 '' make -q

# no way to make it, & loops
bad 2 '' make nosuch
mf <<'X'
a: b
b: a
X
bad 2 '' make
printf '\techo x\n' >makefile
bad 2 '' make
printf 'just words\n' >makefile
bad 2 '' make
printf 'a: ; echo $(B\n' >makefile
bad 2 '' make
printf 'x := y\na:\n' >makefile
bad 2 '' make
rm makefile
bad 2 '' make
printf 'a: ; @echo Upper\n' >Makefile
ok 0 'Upper\n' make
printf 'a: ; @echo lower\n' >makefile
ok 0 'lower\n' make
rm Makefile
ok 0 'in\n' sh -c 'echo "a: ; @echo in" | make -f -'
bad 2 '' make -f nosuch
printf 'b: ; @echo two\n' >two.mk
ok 0 'two\n' make -f makefile -f two.mk b
bad 2 '' make -Z

# macros
mf <<'X'
A = 1
D = $(A)
I ::= $(A)
W :::= $(A) $$(A) $$$$
A = 2
L = one\
   two
C = v # not this
H = a\#b
N$(A) = named
E =
E += 5
D += $(A)
I += $(A)
U ?= u
A ?= 3
S != echo a; echo b; echo
V = x
${V}y = xy
all:
>@echo '$D' "$(I)" '$(W)' '$L' '$(C)$(H)' $(N2) $(N$A) $(E) $U $A
>@echo '$S' $(xy) $(NONE)$$HOME_ '$$' $(.x)
.x = dotted
X
ok 0 '2 2 1 2 1 $(A) $$ one two v a\\ named named 5 u 2\na b  xy $ dotted\n' make
ok 0 '4 4 4 4 4 $(A) $$ one two v a\\ 5 e 4\n' sh -c 'U=e make A=4 "N4=" | sed -n 1p | tr -s " "'
printf 'a b = c\na:\n' >makefile
bad 2 '' make
# where a macro comes from
mf <<'X'
M = file
all: ; @echo '$(M) $(E)' $${M-none}
X
ok 0 'file  none\n' make
ok 0 'file env env\n' env M=env E=env make
ok 0 'env  env\n' env M=env make -e
ok 0 'arg  arg\n' env M=env make -e M=arg
ok 0 'flags  none\n' env MAKEFLAGS='M=flags' make
ok 0 'a b  none\n' env MAKEFLAGS='-s M=a\ b' make
ok 0 '$x  $x\n' make 'M=$$x'
ok 0 '$x  $x\n' make 'M::=$$x'
# changing a value's words
mf <<'X'
O = a.o dir/b.o  c.c o.o.o
P = .c
all:
>@echo '$(O:.o=.c)' '$(O:.o=)' '$(O:$(P)=.z)'
>@echo '$(O:%.o=<%>)' '$(O:dir/%=%)' '$(O:dir/%.o=x/%.y)' '$(O:%=all)' '$(NONE:%=z)'
X
ok 0 'a.c dir/b.c  c.c o.o.c a dir/b  c.c o.o a.o dir/b.o  c.z o.o.o\n<a> <dir/b>  c.c <o.o> a.o b.o  c.c o.o.o a.o x/b.y  c.c o.o.o all all  all all \n' make

# internal macros
mf <<'X'
all: d/x.o /y z.o
>@echo '$@ $*|$(@D) $(@F)|$(^D)|$(^F)'
d/x.o: ; @echo '$@ $(@D) $(@F) $* $(*F)'
/y z.o:
two: q p q p
>@echo '$^|$+|$?'
q p: ; @:
X
ok 0 'd/x.o d x.o d/x x\nall all|. all|d / .|x.o y z.o\n' make
ok 0 'q p|q p q p|q p q p\n' make two

# running commands
mf <<'X'
fails:
>false
>echo not here
goes:
>-false
>@-echo quiet; false
>+@ echo plus
>false; true
one:
>@x=1; echo $$x
>@echo [$$x]
>@echo a \
>  b; \
>echo 'c\
>d'
X
bad 2 'false\n' make
bad 0 'false\nquiet\nplus\nfalse; true\n' make -i goes
bad 0 'false\necho not here\nnot here\n' make -i fails
ok 0 '1\n[]\na b\nc\\\nd\n' make one
bad 2 'false\nquiet\nplus\nfalse; true\n' make goes
ok 0 'false\necho quiet; false\necho plus\nplus\nfalse; true\n' make -n goes
ok 0 'plus\n' sh -c 'make -q goes; [ $? = 1 ]'
# with -k, what doesn't need the failed one is still made
mf <<'X'
all: a b c
a: ; @echo a; exit 3
b: a ; @echo b
c: ; @echo c
X
bad 2 'a\nc\n' make -k
bad 2 'a\n' make -k -S
bad 2 'a\nc\n' env MAKEFLAGS=k make

# rules
mf <<'X'
.SUFFIXES:
.SUFFIXES: .b .a2 .in
.in.b: ; @echo in $< $* $@ '$?'
.a2.b: ; @echo a2 $<
.in:
>@echo single $< $@
.DEFAULT:
>@echo default $< $@
x.b: h
h:
first: ; @echo not first
X
echo >x.in; echo >lone.in; echo >y.a2; echo >y.in; echo >sub.in; mkdir s; echo >s/z.in
ok 0 'in x.in x x.b h x.in\n' make
ok 0 'a2 y.a2\n' make y.b
ok 0 'in s/z.in s/z s/z.b s/z.in\n' make s/z.b
ok 0 'single lone.in lone\n' make lone
ok 0 'default other other\n' make other
# a file that's there goes before one that a rule makes
mf <<'X'
.SUFFIXES:
.SUFFIXES: .q .r .s
.r.q: ; @echo r $<
.s.q: ; @echo s $<
f.r: h
h:
g.r: ; @echo made $@
X
echo >f.s
ok 0 's f.s\n' make f.q
ok 0 'made g.r\nr g.r\n' make g.q
# the first target: no inference rule or name kept for make, but others can start with .
mf <<'X'
.KEPT_NAME: ; @echo no
.c.o: ; @echo no
.sh: ; @echo no
.z.o: ; @echo z
all: ; @echo all
X
ok 0 'z\n' make
sed '/^.z/d' makefile >no.mk
ok 0 'all\n' make -f no.mk
ok 0 'all\n' make -r -f no.mk
printf '.stamp: ; @echo $@\nall: ; @echo all\n' >makefile
ok 0 '.stamp\n' make
# the last commands given count, & rules without any add to the list
mf <<'X'
a: one
a b a: two ; @echo old
a: three
>@echo $^
one two three:
X
ok 0 'one two three\n' make
ok 0 'old\n' make b
mf <<'X'
.SILENT: q
.IGNORE: g
.PHONY: p none
.PRECIOUS: p
.NOTPARALLEL:
q: .WAIT p
>echo q
p:
>echo p $@
g:
>false
none:
X
echo >p; echo >none.sh; echo >none
ok 0 'echo p p\np p\nq\n' make
bad 0 'false\n' make g
ok 0 'make: none is up to date\n' make none
printf '.SILENT:\n.IGNORE:\na:\n\techo a; false\n' >makefile
bad 0 'a\n' make
# built-in rules
printf 'echo sh "$1"\n' >tool.sh
printf 'x:\n' >makefile
ok 0 'cp tool.sh tool\nchmod a+x tool\n' make tool
ok 0 'make: tool is up to date\n' make tool
rm tool
bad 2 '' make -r tool
ok 0 'cc -g -c c.c\n' sh -c 'echo >c.c; make -n CC=cc CFLAGS=-g c.o'
ok 0 'lex  l.l\ncc -g -c lex.yy.c\nrm -f lex.yy.c\nmv lex.yy.o l.o\n' sh -c 'echo >l.l; make -n CC=cc CFLAGS=-g l.o'
rm makefile
ok 0 'cp tool.sh tool\nchmod a+x tool\n' make tool

# archives
mf <<'X'
.SUFFIXES: .txt
l.a: l.a(m1.o) .WAIT l.a(m2.o)
>@echo '$@ $?'
.txt.a:
>@echo '$@ $% $* $< $^ $?'
>@cp $< $%
>@ar -rc $@ $%
>@rm $%
X
echo 1 >m1.txt; echo 2 >m2.txt
ok 0 'l.a m1.o m1 m1.txt m1.txt m1.txt\nl.a m2.o m2 m2.txt m2.txt m2.txt\n' sh -c 'make | grep -v "("'
ok 0 '1\n2\n' ar -p l.a
ok 0 'make: l.a is up to date\n' make
at 1 m1.txt; echo 3 >m2.txt; touch -d 2100-01-01T00:00:00 m2.txt
ok 0 'l.a m2.o m2 m2.txt m2.txt m2.txt\n' sh -c 'make | grep -v "("'
ok 0 '1\n3\n' ar -p l.a

# includes, made when there's a rule
mf <<'X'
F = inc.mk more.mk
-include nosuch.mk
inc.mk: ; @echo made $@; echo 'I = 1' >$@
.gen.mk: ; @cp $< $@
.SUFFIXES: .gen .mk
include $(F) # both
all: ; @echo $(I) $(G)
X
echo 'include deep.mk' >more.gen; echo 'G = g' >deep.mk
ok 0 'made inc.mk\n1 g\n' make all
ok 0 '1 g\n' make all
rm inc.mk
ok 0 'made inc.mk\necho 1 g\n' make -n all
printf 'include nosuch.mk\na:\n' >makefile
bad 2 '' make
printf 'include makefile\na:\n' >makefile
bad 2 '' make
printf 'include = 1\na: ; @echo $(include)\n' >makefile
ok 0 '1\n' make

# makes run by a make
mf <<'X'
all:
>$(MAKE) -f sub.mk X='$(X)'
X
printf 'M = sub\nall:\n\t@echo $(M) $(X)\n\techo done\n' >sub.mk
ok 0 'arg a b\ndone\n' sh -c 'make -s M=arg "X=a b"'
ok 0 "make -f sub.mk X=''\necho sub \necho done\n" env MAKE=make make -n
ok 0 "make -f sub.mk X=''\nsub\necho done\ndone\n" env MAKE=make make -j 4
bad 2 '' make -j 0
ok 0 'all: ; @echo $(MAKEFLAGS)\n' sh -c 'echo "all: ; @echo \$(MAKEFLAGS)" | tee f.mk'
ok 0 '-ek -j3 A=b\n' make -ek -j 3 -f f.mk A=b
printf 'all: ; @echo $(CURDIR) $(SHELL)\n' >makefile
ok 0 "$(pwd -P) /bin/sh\n" env SHELL=/none CURDIR=/none make
ok 0 "/none /bin/sh\n" env SHELL=/none CURDIR=/none make -e
ok 0 "here /bin/sh\n" make CURDIR=here
filt='grep -c "^MM = 1$"'
ok 0 '1\n' make -p MM=1
filt=
# a long chain, & many macros in each other
awk 'BEGIN { for (i = 0; i < 300; i++) printf "V%d = $(V%d)\nt%d: t%d\n", i, i + 1, i, i + 1; print "V300 = end\nt300: ; @echo $(V0)" }' >makefile
ok 0 'end\n' make
printf 'A = $(B)\nB = $(A)\nall: ; echo $(A)\n' >makefile
bad 2 '' make
# a signal ends make & the command, & the half made target goes
mf <<'X'
.PHONY: ph
.PRECIOUS: keep
half keep ph:
>echo x >$@; sleep 9
same:
>sleep 9
dir:
>mkdir dir; sleep 9
two: first
>echo x >$@; sleep 9
first:
>echo x >$@
X
# sends make $2 while it makes $1. Says its status & whether the target's there
sig() { ok 0 "$3" sh -c "make -s $1 2>/dev/null & while ! [ -e $1$4 ]; do sleep 0.05; done; kill -$2 \$!; wait \$!; echo \$?; [ -e $1 ] && echo there; rm -rf $1 first"; }
sig half TERM '143\n'
sig half HUP '129\n'
sig two TERM '143\n'
sig keep TERM '143\nthere\n'
sig ph TERM '143\nthere\n'
sig dir TERM '143\nthere\n'
echo old >same; at 1 same
ok 0 '143\nold\n' sh -c 'echo "same: dep; sleep 9" >same.mk; touch dep; make -s -f same.mk 2>/dev/null & sleep 0.6; kill $!; wait $!; echo $?; cat same'
# what it had run is gone too
ok 0 '0\n' sh -c 'echo "z: ; sleep 7.21" >z.mk; make -s -f z.mk 2>/dev/null & sleep 0.6; kill $!; wait $!; ps -o args= | grep -c "^/bin/sleep 7.21" | tr -d " "'
cat counts >>../counts; cd ..
