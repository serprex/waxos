if [ -d /etc/waxos ]; then asm=/src/wawk/make.awk; else asm=$top/layers/wawk/make.awk; fi
cat >o.wa <<'X'
object
import func far "env" "far" a:i32 -> i32
import func proc_exit "wasi_snapshot_preview1" "proc_exit" code:i32
data text "hello"
reserve room 40
func quiet a:i32 -> i32 a far end
func loud a:i32 a quiet proc_exit end
export loud
export text
X
ok 0 '' env LC_ALL=C awk -f "$asm" o.wa o.o
ok 0 'far U 0 0\nloud T 3 8\nproc_exit U 0 0\nquiet t 2 6\nroom b 8 28\ntext D 0 5\n' nm -P o.o
ok 0 'far U 0 0\nloud T 3 10\nproc_exit U 0 0\nquiet t 2 6\nroom b 10 50\ntext D 0 5\n' nm -P -t o o.o
ok 0 'far U 0 0\nloud T 3 8\nproc_exit U 0 0\ntext D 0 5\n' nm -gPtd o.o
ok 0 'o.o: far U 0 0\no.o: proc_exit U 0 0\n' nm -APu o.o
ok 0 'far U 0 0\nproc_exit U 0 0\ntext D 0 5\nquiet t 2 6\nloud T 3 8\nroom b 8 40\n' nm -Pvt d o.o
ok 0 '                  U far\n00000003 00000008 T loud\n                  U proc_exit\n00000000 00000005 D text\n' nm -g o.o
ok 0 '' ar -rc n.a o.o
ok 0 'n.a[o.o]:\nfar U 0 0\nproc_exit U 0 0\n' nm -Pu n.a
ok 0 'n.a[o.o]: far U 0 0\nn.a[o.o]: proc_exit U 0 0\n' nm -APu n.a
ok 0 'o.o:\nfar U 0 0\nproc_exit U 0 0\nn.a[o.o]:\nfar U 0 0\nproc_exit U 0 0\n' nm -Pu o.o n.a
# a program has only _start to give
filt="cut -d ' ' -f 1,2"
ok 0 "_start T\n" sh -c 'nm -gP "$1" | grep -v U' sh "${WAXBIN:-/bin}/true"
filt=
# none left isn't an error
printf '\0asm\1\0\0\0' >none.o
bad 0 '' nm none.o
bad 1 '' nm o.wa
bad 1 '' nm nosuch
bad 2 '' nm
bad 2 '' nm -t q o.o
# cut short, or with a length that's too large
head -c 200 o.o >cut.o
bad 1 '' nm cut.o
printf '\0asm\1\0\0\0\2\377\377\377\377\17' >long.o
bad 1 '' nm long.o
printf '\0asm\1\0\0\0\7\6\1\1a\3\377\1' >index.o
bad 1 '' nm index.o
