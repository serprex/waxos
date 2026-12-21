if [ -d /etc/waxos ]; then asm=/src/wawk/make.awk; else asm=$top/layers/wawk/make.awk; fi
bin=${WAXBIN:-/bin}
cp "$bin/true" t; chmod 751 t
size() { wc -c <"$1" | tr -d ' '; }
was=$(size t)
ok 0 '' strip t
ok 1 '' test "$(size t)" -ge "$was"
ok 0 'rwxr-x--x\n' sh -c "ls -l t | cut -c 2-10"
ok 0 "_start T\n" sh -c "nm -P t | cut -d ' ' -f 1,2 | grep -v U"
bad 1 "" ls t.strip
# nothing more to take out
cp t t2
ok 0 '' strip t
ok 0 '' cmp t t2
# a link stays one
cp "$bin/true" u; ln -s u s
ok 0 '' strip s
ok 0 'u\n' readlink s
ok 0 '' cmp u t
# an object keeps what the linker needs
printf 'object\nfunc quiet end\nfunc loud quiet end\nexport loud\n' >o.wa
ok 0 '' env LC_ALL=C awk -f "$asm" o.wa o.o
printf 'text\n' >x.o
ok 0 '' ar -rc s.a o.o x.o
ok 0 'loud T 1 4\nquiet t 0 2\n' nm -P o.o
ok 0 '' strip o.o s.a
ok 0 'loud T 1 4\n' nm -P o.o
ok 0 'text\n' ar -p s.a x.o
ok 0 'o.o\nx.o\n' ar -t s.a
bad 1 '' strip x.o
bad 1 '' strip nosuch
bad 2 '' strip
printf '\0asm\1\0\0\0\2\377\377\377\377\17' >long.o
cp long.o long2.o
bad 1 '' strip long.o
ok 0 '' cmp long.o long2.o
