# the headers past C's own: patterns, users, polling, text sets & such
cat >t.c <<'X'
#include <endian.h>
#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <glob.h>
#include <grp.h>
#include <iconv.h>
#include <langinfo.h>
#include <libintl.h>
#include <locale.h>
#include <monetary.h>
#include <nl_types.h>
#include <poll.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>
#include <wchar.h>
#include <wordexp.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static int m(const char *p, const char *s, int fl) { return !fnmatch(p, s, fl); }
// words joined with |
static char joined[500];
static char *join(char **v, size_t n) {
	*joined = 0;
	for (size_t i = 0; i < n; i++) snprintf(joined + strlen(joined), sizeof joined - strlen(joined), "%s%s", i ? "|" : "", v[i]);
	return v[n] ? "no NULL" : joined;
}
static int g(const char *p, int fl, const char *want) {
	glob_t o;
	int r = glob(p, fl, NULL, &o);
	if (r) return -r;
	r = !strcmp(join(o.gl_pathv, o.gl_pathc), want);
	if (!r) printf("%s gives %s\n", p, joined);
	globfree(&o);
	return r;
}
static int w(const char *p, int fl, const char *want) {
	wordexp_t o;
	int r = wordexp(p, &o, fl);
	if (r) return -r;
	r = !strcmp(join(o.we_wordv, o.we_wordc), want);
	if (!r) printf("%s gives %s\n", p, joined);
	wordfree(&o);
	return r;
}
// n bytes of in as another set. Gives what iconv does
static char out[64];
static size_t outn;
static long conv(const char *to, const char *from, const char *in, size_t n) {
	iconv_t c = iconv_open(to, from);
	char *i = (char *)in, *o = out;
	size_t ol = sizeof out;
	if (c == (iconv_t)-1) return -2;
	errno = 0;
	long r = iconv(c, &i, &n, &o, &ol);
	outn = o - out;
	iconv_close(c);
	return r;
}
#define OUT(s) (outn == sizeof s - 1 && !memcmp(out, s, outn))
static void touch(const char *p) { close(creat(p, 0644)); }
static long ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000 + t.tv_nsec / 1000000; }
static int got;
static void handler(int s) { got = s; }

int main(void) {
	// C has a character for each byte
	char mb[8];
	wchar_t wc, ws[8];
	T(MB_CUR_MAX == 1 && !strcmp(setlocale(LC_ALL, NULL), "C") && !strcmp(nl_langinfo(CODESET), "ASCII") && mblen("é", 2) == 1 && m("??", "é", 0) && !m("?", "é", 0));
	for (int i = 0; i < 256; i++) {
		char c = i;
		T(mbtowc(&wc, &c, 1) == (i > 0) && wctomb(mb, wc) == 1 && *mb == c && btowc(i) == (wint_t)wc && wctob(wc) == i);
	}
	T(wctomb(mb, 0xe9) == -1 && errno == EILSEQ && wctob(0xe9) == EOF && snprintf(mb, 8, "%lc", 0x20ac) == -1 && mbstowcs(ws, "é", 8) == 2 && wcstombs(mb, ws, 8) == 2 && !strcmp(mb, "é"));
	T(sscanf("é", "%ls", ws) == 1 && wcslen(ws) == 2 && snprintf(mb, 8, "%ls", ws) == 2 && !strcmp(mb, "é"));
	// LC_ALL goes before a category's own, & that before LANG
	unsetenv("LC_ALL");
	unsetenv("LC_CTYPE");
	setenv("LANG", "C.UTF-8", 1);
	T(!strcmp(setlocale(LC_ALL, ""), "C.UTF-8") && MB_CUR_MAX == 4 && !strcmp(setlocale(LC_CTYPE, NULL), "C.UTF-8"));
	setenv("LC_CTYPE", "POSIX", 1);
	T(setlocale(LC_ALL, "") && MB_CUR_MAX == 1 && !strcmp(setlocale(LC_CTYPE, NULL), "C") && !strcmp(setlocale(LC_TIME, NULL), "C.UTF-8"));
	setenv("LC_ALL", "C.UTF-8", 1);
	T(setlocale(LC_CTYPE, "") && MB_CUR_MAX == 4 && setlocale(LC_NUMERIC, "C") && MB_CUR_MAX == 4);
	// one it lacks changes nothing
	setenv("LC_ALL", "fr_FR.UTF-8", 1);
	T(!setlocale(LC_ALL, "") && !setlocale(LC_CTYPE, "") && !setlocale(LC_ALL, "fr_FR.UTF-8") && MB_CUR_MAX == 4);
	setenv("LC_ALL", "", 1);
	setenv("LC_TIME", "fr_FR.UTF-8", 1);
	T(!setlocale(LC_ALL, "") && !setlocale(LC_TIME, "") && MB_CUR_MAX == 4 && setlocale(LC_CTYPE, "") && MB_CUR_MAX == 1);
	unsetenv("LC_TIME");
	unsetenv("LC_CTYPE");
	unsetenv("LANG");
	T(!strcmp(setlocale(LC_ALL, ""), "C") && setlocale(LC_ALL, "C.UTF-8") && !strcmp(setlocale(LC_ALL, setlocale(LC_ALL, NULL)), "C.UTF-8"));
	setenv("LC_ALL", "C", 1);
	T(mblen("é", 2) == 2 && btowc(0xe9) == WEOF && sscanf("é", "%ls", ws) == 1 && *ws == 0xe9 && !ws[1]);

	T(m("*.c", "a.c", 0) && !m("*.c", "a.h", 0) && m("a*b*c", "aXbYbZc", 0) && m("", "", 0) && !m("", "a", 0) && m("**", "", 0) && !m("a", "", 0));
	T(m("[a-c]?[!x]", "bzy", 0) && !m("[a-c]?[!x]", "bzx", 0) && m("[]]", "]", 0) && m("[!]]", "a", 0) && m("[a", "[a", 0) && m("[[:digit:]x]", "7", 0));
	T(m("[a-]", "-", 0) && m("[[.-.]]", "-", 0) && m("[[=a=]b]", "a", 0) && m("[\\]]", "]", 0) && m("[\\]", "\\", FNM_NOESCAPE) && !m("[b-a]", "a", 0));
	T(m("\\*", "*", 0) && !m("\\*", "a", 0) && m("\\*", "\\a", FNM_NOESCAPE) && !m("a\\", "a", 0) && !m("a\\", "ab", 0));
	T(m("*", "a/b", 0) && !m("*", "a/b", FNM_PATHNAME) && m("*/b", "a/b", FNM_PATHNAME) && !m("a?b", "a/b", FNM_PATHNAME) && !m("a[/]b", "a/b", FNM_PATHNAME));
	T(!m("*/b", "a/c/b", FNM_PATHNAME) && m("a[/]b", "a[/]b", FNM_PATHNAME));
	T(!m("*", ".a", FNM_PERIOD) && !m("?a", ".a", FNM_PERIOD) && !m("[.]a", ".a", FNM_PERIOD) && m(".*", ".a", FNM_PERIOD) && m("*/*", "a/.b", FNM_PERIOD));
	T(!m("*/*", "a/.b", FNM_PERIOD | FNM_PATHNAME) && m("a*", "a.b", FNM_PERIOD));
	T(m("AbÉ[x-z]", "aBéY", FNM_CASEFOLD) && !m("A", "a", 0) && m("?", "é", 0) && m("[é-ë]", "ê", 0) && m("??", "\xff\xe9", 0) && m("[[:upper:]]", "a", FNM_CASEFOLD));

	mkdir("d", 0755);
	mkdir("d/e", 0755);
	touch("d/b.c");
	touch("d/a.c");
	touch("d/.h.c");
	touch("d/e/x.c");
	touch("d/*");
	T(g("d/*.c", 0, "d/a.c|d/b.c") == 1 && g("*/*/*", 0, "d/e/x.c") == 1 && g("d/*/", 0, "d/e/") == 1 && g("d//[e]", GLOB_MARK, "d//e/") == 1);
	T(g("d/\\*", 0, "d/*") == 1 && g("d/.*.c", 0, "d/.h.c") == 1 && g("d/e", GLOB_MARK, "d/e/") == 1 && g("d/a.c/", 0, "") == -GLOB_NOMATCH);
	T(g("d/no*", 0, "") == -GLOB_NOMATCH && g("no/*", GLOB_ERR, "") == -GLOB_NOMATCH && g("no\\*", GLOB_NOCHECK, "no\\*") == 1 && g("", 0, "") == -GLOB_NOMATCH);
	glob_t o = { .gl_offs = 2 };
	T(!glob("d/*.c", GLOB_DOOFFS, NULL, &o) && !glob("d/e", GLOB_DOOFFS | GLOB_APPEND, NULL, &o) && o.gl_pathc == 3);
	T(!o.gl_pathv[0] && !o.gl_pathv[1] && !strcmp(join(o.gl_pathv + 2, 3), "d/a.c|d/b.c|d/e"));
	globfree(&o);

	setenv("V", "x  y", 1);
	unsetenv("NONE");
	T(w("a 'b  c' \"$V\" $V d/*.c", 0, "a|b  c|x  y|x|y|d/a.c|d/b.c") == 1 && w("", 0, "") == 1 && w(" $NONE ", 0, "") == 1 && w("''", 0, "") == 1);
	T(w("$(echo 'a)' b | cat) $((1 + (2))) `echo c`", 0, "a)|b|3|c") == 1 && w("${NONE:-a b} a\\ b a#b #c", 0, "a|b|a b|a#b") == 1);
	T(w("a|b", 0, "") == -WRDE_BADCHAR && w("a\nb", 0, "") == -WRDE_BADCHAR && w("'a\n|'", 0, "a\n|") == 1 && w("{a}", 0, "") == -WRDE_BADCHAR);
	T(w("'a", 0, "") == -WRDE_SYNTAX && w("\"a", 0, "") == -WRDE_SYNTAX && w("${a", 0, "") == -WRDE_SYNTAX && w("a\\", 0, "") == -WRDE_SYNTAX);
	T(w("$NONE", WRDE_UNDEF, "") == -WRDE_BADVAL && w("$V b", WRDE_UNDEF, "x|y|b") == 1 && w("${V!}", WRDE_UNDEF, "") == -WRDE_SYNTAX);
	T(w("$(echo a)", WRDE_NOCMD, "") == -WRDE_CMDSUB && w("\"`a`\"", WRDE_NOCMD, "") == -WRDE_CMDSUB && w("${V:-$(a)}", WRDE_NOCMD, "") == -WRDE_CMDSUB);
	T(w("$((1+1)) '$(a)' \\$x", WRDE_NOCMD, "2|$(a)|$x") == 1 && w("$((echo a) | cat)", WRDE_NOCMD, "") == -WRDE_CMDSUB);
	T(w("$'\\'' $(a) '", WRDE_NOCMD, "") == -WRDE_CMDSUB && w("$\\\n(a)", WRDE_NOCMD, "") == -WRDE_BADCHAR && w("a #'\n$(a)'", WRDE_NOCMD, "a") == 1);
	wordexp_t we = { .we_offs = 1 };
	T(!wordexp("a", &we, WRDE_DOOFFS) && !wordexp("b c", &we, WRDE_DOOFFS | WRDE_APPEND) && !we.we_wordv[0] && !strcmp(join(we.we_wordv + 1, we.we_wordc), "a|b|c"));
	T(!wordexp("z", &we, WRDE_REUSE) && !strcmp(join(we.we_wordv, we.we_wordc), "z"));
	wordfree(&we);

	struct passwd *p = getpwnam("root"), pw, *pp;
	char b[1024];
	T(p && p->pw_uid == 0 && p->pw_gid == 0 && *p->pw_dir == '/' && *p->pw_shell == '/' && (p = getpwuid(0)) && !strcmp(p->pw_name, "root"));
	errno = 0;
	T(!getpwnam("nosuch") && !errno && !getpwnam_r("nosuch", &pw, b, sizeof b, &pp) && !pp);
	T(!getpwuid_r(0, &pw, b, sizeof b, &pp) && pp == &pw && pw.pw_name == b && getpwuid_r(0, &pw, b, 3, &pp) == ERANGE && !pp);
	T((p = getpwent()) && !strcmp(p->pw_name, "root"));
	while (getpwent()) ;
	setpwent();
	T((p = getpwent()) && !strcmp(p->pw_name, "root"));
	endpwent();
	struct group *gr = getgrgid(0), gg, *gp;
	T(gr && !strcmp(gr->gr_name, "root") && (gr = getgrnam("root")) && gr->gr_gid == 0 && gr->gr_mem);
	T(!getgrnam_r("root", &gg, b + 1, sizeof b - 1, &gp) && gp && !strcmp(gg.gr_name, "root") && getgrgid_r(0, &gg, b, 8, &gp) == ERANGE && !gp);
	T((gr = getgrent()) && !strcmp(gr->gr_name, "root"));
	endgrent();

	struct utsname u;
	struct statvfs v;
	T(!uname(&u) && !strcmp(u.sysname, "waxos") && *u.machine);
	T(!statvfs(".", &v) && v.f_frsize >= 512 && v.f_blocks >= v.f_bfree && v.f_namemax == 255 && !fstatvfs(1, &v) && statvfs("nosuch", &v) && errno == ENOENT);

	int fd[2], fd2[2];
	pipe(fd);
	struct pollfd pf[4] = { { fd[0], POLLIN }, { fd[1], POLLOUT }, { -1, POLLIN, 7 }, { 99, POLLIN } };
	T(poll(pf, 3, 0) == 1 && !pf[0].revents && pf[1].revents == POLLOUT && !pf[2].revents);
	T(poll(pf, 4, -1) == 2 && pf[3].revents == POLLNVAL && pf[1].revents == POLLOUT);
	long t = ms();
	T(poll(pf, 1, 50) == 0 && ms() - t >= 49 && ms() - t < 2000);
	t = ms();
	T(!poll(NULL, 0, 30) && ms() - t >= 29 && !nanosleep(&(struct timespec){ 0, 30000000 }, NULL) && ms() - t >= 58);
	// a way the fd can't go is never ready
	pf[0].events = POLLOUT;
	t = ms();
	T(!poll(pf, 1, 30) && ms() - t >= 29);
	pf[0].events = POLLIN | POLLRDNORM;
	write(fd[1], "x", 1);
	T(poll(pf, 1, -1) == 1 && pf[0].revents == (POLLIN | POLLRDNORM));
	fd_set r, wr;
	FD_ZERO(&r);
	FD_ZERO(&wr);
	FD_SET(fd[0], &r);
	FD_SET(fd[1], &wr);
	T(select(fd[1] + 1, &r, &wr, NULL, NULL) == 2 && FD_ISSET(fd[0], &r) && FD_ISSET(fd[1], &wr) && !FD_ISSET(fd[1], &r));
	read(fd[0], b, 1);
	T(!select(fd[0] + 1, &r, NULL, NULL, &(struct timeval){ 0, 20000 }) && !FD_ISSET(fd[0], &r));
	FD_SET(99, &r);
	T(select(100, &r, NULL, NULL, NULL) == -1 && errno == EBADF && select(-1, NULL, NULL, NULL, NULL) == -1 && errno == EINVAL);
	close(fd[1]);
	T(poll(pf, 1, -1) == 1 && pf[0].revents & POLLHUP);
	pipe(fd2);
	close(fd2[0]);
	T(poll(&(struct pollfd){ fd2[1], POLLOUT }, 1, -1) == 1);
	int f = open("d/a.c", O_RDONLY), dir = open("d", O_RDONLY);
	struct pollfd files[2] = { { f, POLLIN }, { dir, POLLIN } };
	T(poll(files, 2, -1) == 2 && files[0].revents & POLLIN);
	sigset_t all, none;
	sigfillset(&all);
	sigemptyset(&none);
	signal(SIGUSR1, handler);
	sigprocmask(SIG_SETMASK, &all, NULL);
	raise(SIGUSR1);
	T(!got && ppoll(NULL, 0, NULL, &none) == -1 && errno == EINTR && got == SIGUSR1 && !pselect(0, NULL, NULL, NULL, &(struct timespec){ 0, 1 }, &none));
	T(ppoll(NULL, 0, &(struct timespec){ 0, -1 }, NULL) == -1 && errno == EINVAL);
	T(kill(999999, 0) == -1 && errno == ESRCH && getppid() >= 0);

	T(!conv("utf8", "UTF-8", "aé😀", 7) && OUT("aé😀") && !conv("UTF-8", "ascii", "ab\0c", 4) && OUT("ab\0c") && conv("UTF-8", "ASCII", "a\xe9", 2) == -1 && errno == EILSEQ && OUT("a"));
	T(conv("ASCII", "UTF-8", "a€b", 5) == 1 && OUT("a?b") && conv("ASCII//TRANSLIT", "UTF-8", "a€b", 5) == 1 && OUT("a?b") && conv("ASCII//NON_IDENTICAL_DISCARD", "UTF-8", "a€b", 5) == 1 && OUT("ab"));
	T(conv("ASCII//IGNORE", "UTF-8", "a€\xff" "b", 6) == 1 && OUT("ab") && conv("ASCII//NON_IDENTICAL_DISCARD", "UTF-8", "a\xff", 2) == -1 && errno == EILSEQ);
	T(conv("UTF-8", "UTF-8", "a\xe2\x82", 3) == -1 && errno == EINVAL && OUT("a"));
	T(conv("nosuch", "UTF-8", "", 0) == -2 && errno == EINVAL && conv("UTF-8", "US-ASCII", "", 0) == -2 && conv("UTF-8//NO", "UTF-8", "", 0) == -2);
	iconv_t c = iconv_open("UTF-8", "UTF-8");
	char *in = "aé", *op = b;
	size_t il = 3, ol = 2;
	T(iconv(c, &in, &il, &op, &ol) == (size_t)-1 && errno == E2BIG && il == 2 && ol == 1 && (ol = 2) && !iconv(c, &in, &il, &op, &ol) && op - b == 3 && !il && !memcmp(b, "aé", 3));
	iconv_close(c);

	T(!strcmp(nl_langinfo(CODESET), "UTF-8") && !strcmp(nl_langinfo(DAY_7), "Saturday") && !strcmp(nl_langinfo(ABMON_12), "Dec") && !strcmp(nl_langinfo(MON_1), "January"));
	T(!strcmp(nl_langinfo(ABDAY_1), "Sun") && !strcmp(nl_langinfo(ABMON_1), "Jan") && !*nl_langinfo(ALT_DIGITS) && !*nl_langinfo(-1) && !strcmp(nl_langinfo(PM_STR), "PM"));
	T(strfmon(b, 100, "%n|%i|%.0n%%", 1234.567, -2.0, 3.7) == 16 && !strcmp(b, "1234.57|-2.00|4%"));
	T(strfmon(b, 100, "[%10n|%-10n|%=*#5n|%(#3n|%(#3n]", 1.5, 1.5, -12.0, -1.0, 1.0) > 0 && !strcmp(b, "[      1.50|1.50      |-***12.00|(  1.00)|   1.00 ]"));
	T(strfmon(b, 5, "%n", 10.0) == -1 && errno == E2BIG && strfmon(b, 6, "%n", 10.0) == 5);
	T(catopen("x", NL_CAT_LOCALE) == (nl_catd)-1 && !strcmp(catgets((nl_catd)-1, 1, 1, "def"), "def"));
	T(!strcmp(gettext("hi"), "hi") && !strcmp(ngettext("a", "b", 1), "a") && !strcmp(ngettext("a", "b", 0), "b"));
	T(!strcmp(textdomain(NULL), "messages") && !strcmp(textdomain("x"), "x") && !strcmp(textdomain(NULL), "x") && !strcmp(textdomain(""), "messages"));
	T(!strcmp(bindtextdomain("x", "/l"), "/l") && !strcmp(bindtextdomain("x", NULL), "/l") && !bind_textdomain_codeset("x", NULL) && !strcmp(bind_textdomain_codeset("x", "UTF-8"), "UTF-8"));
	T(htobe16(0x1234) == 0x3412 && htobe32(0x12345678) == 0x78563412 && be64toh(0x0102030405060708) == 0x0807060504030201 && le32toh(5) == 5 && BYTE_ORDER == LITTLE_ENDIAN);
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t </dev/null
# each header works alone, & twice
for h in endian fnmatch glob grp iconv langinfo libintl monetary nl_types poll pwd sys/select sys/statvfs sys/utsname wordexp; do
	printf '#include <%s.h>\n#include <%s.h>\nint main(void) { return 0; }\n' $h $h >h.c
	ok 0 '' c17 -c h.c
done
