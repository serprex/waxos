# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin
# c17 is built with no C compiler: cc0.awk makes a first one, which makes the real one. That has to give itself again
set -e
d=$PWD/layers/posix-c-dev b=$PWD/layers/base/boot
root=$(cd "$1" && pwd)
host=$PWD/target/x86_64-unknown-linux-musl/release/waxhost
# -w hasn't built it
[ -x "$host" ] || cargo build --release -q -p waxhost --target x86_64-unknown-linux-musl
t=${root%/*}/c17
rm -rf "$t"
mkdir -p "$t/bin" "$t/o" "$root/usr/lib" "$root/test"
export C17ROOT="$root" LC_ALL=C
x() { WAXBIN="$t/bin" "$host" "$@"; }
same() { cmp "$1" "$2" || { echo "build.sh: $3" >&2; exit 1; }; }

# w0, from what's in git
cp $b/hex.wasm "$t/bin/hex"
x hex <$b/h1.hex >"$t/bin/h1"
x h1 <$b/w0.h1 >"$t/bin/w0"

awk -f $d/c17/cc0.awk $d/root/usr/include $d/c17/*.c $d/libc/*.c >"$t/c17.w0"
x w0 <"$t/c17.w0" >"$t/bin/c17a"

# libc. ar needs it to be made, & it needs ar
(cd "$t/o" && x c17a -c $d/libc/*.c)
for l in c m rt xnet dl; do printf '!<arch>\n' >"$root/usr/lib/lib$l.a"; done
x c17a -o "$t/bin/ar" $d/ar/ar.c "$t"/o/*.o
rm "$root/usr/lib/libc.a"
# the archive keeps their times, & each build should give the same bytes
TZ=UTC0 touch -t 198001010000 "$t"/o/*.o
(cd "$t/o" && x ar -rc "$root/usr/lib/libc.a" *.o)

x c17a -o "$t/bin/c17" $d/c17/*.c
x c17 -o "$t/c17" $d/c17/*.c
same "$t/c17" "$t/bin/c17" "c17 doesn't make itself again"
cp "$t/bin/c17" "$root/bin/c17$2"
x c17 -o "$root/bin/ar$2" $d/ar/ar.c
x c17 -o "$root/bin/yacc$2" $d/yacc/yacc.c
x c17 -o "$root/bin/lex$2" $d/lex/lex.c
for l in y l; do
	mkdir "$t/$l"
	(cd "$t/$l" && x c17 -c $d/lib$l/*.c && TZ=UTC0 touch -t 198001010000 *.o && x ar -rc "$root/usr/lib/lib$l.a" *.o)
done
cp $d/test/*.sh "$root/test/"
rm -r "$t"
