# QuickJS, a JavaScript engine, as kept up by quickjs-ng. There are no threads, so no Worker & no Atomics, & no modules in C
#   qjs              a prompt, where .help has help
#   qjs FILE.js      runs a script in the current dir. --std has std & os there as globals
#   qjs -e 'print(1)'
# sh & what posix has are for std.popen & os.exec
version=0.19.0
source='https://github.com/quickjs-ng/quickjs/archive/refs/tags/v0.19.0.tar.gz 99e20b45dc75293abad3a795957de1a5302e16bdbc707c93550aaf20c9891baf'
needs='base wash posix'
tools=posix-xsi
wants=cwd
run=qjs
build() {
	cd quickjs-0.19.0
	# cutils.h then has no threads, & asks getentropy for random numbers
	{ printf '#include "bits.h"\n#define EMSCRIPTEN\n'; cat cutils.h; echo '#undef EMSCRIPTEN'; } >c.h
	mv c.h cutils.h
	# C has no goto to an address
	sed 's/^#define DIRECT_DISPATCH  1/#define DIRECT_DISPATCH 0/' quickjs.c >q.c
	mv q.c quickjs.c
	# there is 1 MB of stack, & it has to notice before that is full
	c17 -I ../include -I . -D _XOPEN_SOURCE=800 -D __STDC_NO_ATOMICS__=1 -D "JS_DEFAULT_STACK_SIZE=(768 * 1024)" -D '__attribute__(x)=' -D '__attribute(x)=' \
		-D '__builtin_expect(a,b)=(a)' -o "$root/bin/qjs" qjs.c quickjs-libc.c quickjs.c libregexp.c libunicode.c dtoa.c \
		gen/repl.c gen/standalone.c -l m
}
