# git, which keeps the history of files, with http & https to reach others'
#   git clone https://github.com/OWNER/REPO
# In its box it sees the dir it's started in & below, so start it at the top of a repo, or have it run without one: wick unbox git
# What git config --global sets is kept in its own /var
version=2.98.0
source='https://www.kernel.org/pub/software/scm/git/git-2.98.0.tar.gz c11dc31fe699c007d646d1d109be63afceb6da1e0c33b71b6e0e7bab4b95bca7
https://curl.se/ca/cacert-2026-12-03.pem e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12'
# hooks, git submodule & such are for sh. vi & more are what it starts to edit & show
needs=posix-upe
tools='posix-xsi zlib mbedtls libcurl'
wants='cwd net keep /etc/resolv.conf'
programs="daemon http-backend sh-i18n--envsubst"
scripts="filter-branch merge-octopus merge-one-file merge-resolve quiltimport request-pull submodule sh-i18n sh-setup"
absent="git-archimport git-cvsexportcommit git-cvsimport git-cvsserver git-difftool git-gui git-http-push git-imap-send git-instaweb git-mergetool
	git-p4 git-send-email git-shell git-svn gitk gitweb"
# edit FILE SED   it has to change something
edit() {
	sed "$2" "$1" >edited
	if cmp -s "$1" edited; then echo "nothing to change in $1"; return 1; fi
	cat edited >"$1"
}
# objs NAME: the .c files that its Makefile always has in that
objs() { sed -n "s/^$1 += \([a-z].*\)\.o\$/\1.c/p" Makefile; }
# c DIR FLAGS.. -- FILES..   compiles them to o/DIR. Each .o starts with DIR, as an .a can only have one of a name
c() (
	o=o/$1
	flags=
	shift
	while [ "$1" != -- ]; do flags="$flags $1"; shift; done
	shift
	mkdir -p $o
	cd $o
	c17 -c -I "$src/../include" -I "$src" -I "$src/compat/regex" -D _XOPEN_SOURCE=800 $flags $(for f; do echo "$src/$f"; done)
	for f in *.o; do mv $f $(echo $o | tr / -)-$f; done
)
build() {
	cd git-$version
	src=$PWD
	edit compat/posix.h "/^#define _XOPEN_SOURCE 600/s/.*/#include \"waxos.h\"/"
	# more shows colours as ^[[m. git config color.pager true has them, for another pager
	edit pager.c "s/^int pager_use_color = 1/int pager_use_color = 0/"
	edit common-init.c "s/git_resolve_executable_dir(argv\[0\])/git_resolve_executable_dir(git_found(argv[0]))/"
	edit http.c "s,^	set_from_env(&ssl_cainfo,	if (!ssl_cainfo) ssl_cainfo = system_path(\"etc/git/cert.pem\");&,"
	cp ../waxos.c compat/
	sh GIT-VERSION-GEN . version-def.h.in version-def.h
	# what needs perl, python, tk or an editor of its own is left out, & so git help has none of it
	sh tools/generate-cmdlist.sh $(for p in $absent; do echo "--exclude-program $p"; done) . command-list.h
	sh tools/generate-configlist.sh . config-list.h
	sh tools/generate-hooklist.sh . hook-list.h
	{
		objs LIB_OBJS
		objs REFTABLE_OBJS
		echo varint.c unix-socket.c unix-stream-server.c sha1dc_git.c sha256/block/sha256.c compat/waxos.c
		echo compat/fopen.c compat/mmap.c compat/qsort_s.c compat/strcasestr.c compat/stub/procinfo.c
	} | tr ' ' '\n' | sort -u >lib
	for d in $(sed -n 's,/[^/]*$,,p' lib | sort -u); do
		c $d -- $(grep "^$d/[^/]*\$" lib)
	done
	c sha1dc -D SHA1DC_NO_STANDARD_INCLUDES -D SHA1DC_INIT_SAFE_HASH_DEFAULT=0 -D 'SHA1DC_CUSTOM_INCLUDE_SHA1_C="git-compat-util.h"' \
		-D 'SHA1DC_CUSTOM_INCLUDE_UBC_CHECK_C="git-compat-util.h"' -- sha1dc/sha1.c sha1dc/ubc_check.c
	c compat/regex -D GAWK -D NO_MBSUPPORT -- compat/regex/regex.c
	c top -- $(grep -v / lib) common-main.c
	c builtin -- git.c $(objs BUILTIN_OBJS)
	c programs -- $(for p in $programs; do echo $p.c; done)
	c http -- http.c http-walker.c remote-curl.c http-fetch.c
	ar -rc libgit.a $(find o -name '*.o' ! -path 'o/builtin/*' ! -path 'o/programs/*' ! -path 'o/http/*')
	link() { c17 -o "$root/bin/$1" $2 libgit.a $3 -l z; }
	link git "$(echo o/builtin/*.o)"
	for p in $programs; do link git-$p o/programs/o-programs-$p.o; done
	http='o/http/o-http-http.o o/http/o-http-http-walker.o'
	link git-remote-https "o/http/o-http-remote-curl.o $http" '-l curl -l mbedtls'
	link git-http-fetch "o/http/o-http-http-fetch.o $http" '-l curl -l mbedtls'
	strip "$root"/bin/*
	# a candle has no links
	printf '#!/bin/sh\nexec git-remote-https "$@"\n' >"$root/bin/git-remote-http"
	for p in receive-pack upload-archive upload-pack; do printf '#!/bin/sh\nexec git %s "$@"\n' $p >"$root/bin/git-$p"; done
	for p in $scripts; do
		sed 's,@SHELL_PATH@,/bin/sh,; s,@DIFF@,diff,; s,@LOCALEDIR@,/usr/share/locale,; s,@USE_GETTEXT_SCHEME@,fallthrough,; s,@PAGER_ENV@,LESS=FRX LV=-c,' \
			git-$p.sh >"$root/bin/git-$p"
	done
	mkdir -p "$root/etc/git/templates"
	cp ../cacert-2026-12-03.pem "$root/etc/git/cert.pem"
	cd templates
	for f in hooks/*.sample; do
		sed 's,@PERL_PATH@,perl,' $f >edited
		cat edited >$f
	done
	find description hooks/*.sample info/exclude | pax -r -w "$root/etc/git/templates"
}
