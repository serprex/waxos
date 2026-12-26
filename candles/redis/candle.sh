# Redis, a server that keeps data in memory, & redis-cli to talk to it. Its run is the server, at port 6379. More flags can follow
#   ./run.sh -l redis -- sh -c 'redis-server --save "" >log & sleep 1; redis-cli set a 1; redis-cli get a'
version=8.12.2
source='https://download.redis.io/releases/redis-8.12.2.tar.gz 4e8d8d5d9922eff2357a1c091bf1dc88438c3cded5dd1a826b38d0a8dd667c00'
tools=posix-xsi
wants='cwd net /etc/resolv.conf'
run=redis-server
# edit FILE SED..
edit() {
	f=$1
	shift
	sed "$@" "$f" >edited
	cat edited >"$f"
}
# lib NAME FLAGS.. -- FILES..   makes a library of one in deps/
lib() (
	name=$1
	flags=
	shift
	while [ "$1" != -- ]; do flags="$flags $1"; shift; done
	shift
	cd "deps/$name"
	mkdir -p o
	cd o
	c17 -c -I ../../../../include -D _XOPEN_SOURCE=800 $flags $(for f; do echo "../$f"; done)
	ar -rc "../../lib$name.a" *.o
)
fix() {
	# c17 can't pack structs. Redis needs strings at odd addresses, so their headers end where the text starts
	for f in src/sds.[ch] src/mstr.[ch] src/debug.c src/object.c deps/hiredis/sds.[ch]; do
		edit $f 's/sizeof(struct \([a-z]*hdr[0-9#T]*\) *)/offsetof(struct \1, buf)/g'
	done
	edit src/object.h 's/^    unsigned \([a-z_]* : [0-9];\)/    unsigned char \1/'
	# there's no syslog yet, so its settings aren't known
	edit src/config.c '/"syslog-/d; /^configEnum syslog_facility_enum/,/^};/d'
	edit src/server.c -e '/if (server.syslog_enabled) syslog(/d' -e '/^    if (server.syslog_enabled) {/,/^    }/d'
	for f in src/fmacros.h deps/hiredis/fmacros.h; do edit $f '/define _XOPEN_SOURCE/d'; done
	edit src/util.c 's/^#if defined(__linux__) || defined(__sun)$/#if 1/'
	edit deps/croaring/include/roaring/portability.h '/^#warning/d'
	edit deps/hdr_histogram/hdr_histogram.c 's/^#error "Unable to determine atomic.*/#include "hdr_atomic.h"/'
	find src deps -name '*.c' | while read -r f; do
		{ echo '#include "waxos.h"'; cat "$f"; } >edited
		cat edited >"$f"
	done
	cat >src/release.h <<-'END'
		#include "version.h"
		#define REDIS_GIT_SHA1 "00000000"
		#define REDIS_GIT_DIRTY "0"
		#define REDIS_BUILD_ID_RAW REDIS_VERSION
	END
}
# the files its Makefile has for a program
files() { sed -n "s/^$1=//p" Makefile | tr ' ' '\n' | sed 's/\.o$/.c/'; }
build() {
	cd redis-$version
	fix
	lib hiredis -- alloc.c async.c hiredis.c net.c read.c sds.c sockcompat.c
	lib linenoise -- linenoise.c
	lib hdr_histogram -D 'HDR_MALLOC_INCLUDE="hdr_redis_malloc.h"' -- hdr_histogram.c
	lib fpconv -- fpconv_dtoa.c
	lib xxhash -- xxhash.c
	lib tre -D TRE_REGEX_T_FIELD=value -I ../local_includes -I ../lib -- $(cd deps/tre && ls lib/*.c)
	lib croaring -D ROARING_DISABLE_X64=1 -D DISABLENEON=1 -I ../include -I ../src -- $(cd deps/croaring && find src -name '*.c')
	lib lua -D LUA_ANSI -D ENABLE_CJSON_GLOBAL -D REDIS_STATIC= -D LUA_USE_MKSTEMP -- $(cd deps/lua && ls src/*.c | grep -Ev '/(lua|luac|print)\.c$')
	cd src
	mkdir o
	flags=
	for d in hiredis linenoise lua/src hdr_histogram fpconv xxhash croaring/include; do flags="$flags -I ../../deps/$d"; done
	all=$(for p in SERVER CLI BENCHMARK; do files REDIS_${p}_OBJ; done | sort -u | sed 's,^,../,')
	(cd o && c17 -c -I ../../../include -D _XOPEN_SOURCE=800 -D REDIS_STATIC= $flags $all)
	for p in server cli benchmark; do
		c17 -o "$root/bin/redis-$p" $(files REDIS_$(echo $p | tr a-z A-Z)_OBJ | sed 's,\(.*\)\.c$,o/\1.o,') -L ../deps \
			-l hiredis -l linenoise -l hdr_histogram -l fpconv -l xxhash -l tre -l croaring -l lua
	done
}
