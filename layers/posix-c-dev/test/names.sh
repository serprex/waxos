# streams in memory, locale_t, wide text, addresses, & what a program can ask of the system
cat >t.c <<'X'
#define _XOPEN_SOURCE 800
#include <arpa/inet.h>
#include <cpio.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <langinfo.h>
#include <libintl.h>
#include <limits.h>
#include <locale.h>
#include <monetary.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <tar.h>
#include <time.h>
#include <unistd.h>
#include <wchar.h>
#include <wctype.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
static char b[200];
static const char *v6(const char *s) {
	unsigned char a[16];
	return inet_pton(AF_INET6, s, a) == 1 ? inet_ntop(AF_INET6, a, b, sizeof b) : "no";
}

int main(void) {
	char m[20] = "hello", *p;
	size_t n;
	FILE *f = fmemopen(m, 5, "r");
	T(f && fread(b, 1, 99, f) == 5 && feof(f) && !fseek(f, -2, SEEK_END) && fgetc(f) == 'l' && ftell(f) == 4 && fputc('x', f) == EOF && fseek(f, 6, SEEK_SET) == -1 && errno == EINVAL && fileno(f) == -1 && errno == EBADF && !fclose(f));
	T((f = fmemopen(m, 20, "a")) && fputs(" you", f) >= 0 && !fflush(f) && !strcmp(m, "hello you") && !fclose(f));
	T((f = fmemopen(m, 20, "r+")) && fputs("J", f) >= 0 && !fseek(f, 1, SEEK_SET) && fgetc(f) == 'e' && !fclose(f) && !strcmp(m, "Jello you"));
	T((f = fmemopen(m, 4, "w")) && !*m && fputs("abcdef", f) >= 0 && fflush(f) == EOF && errno == ENOSPC && !memcmp(m, "abcd", 4));
	fclose(f);
	T((f = fmemopen(NULL, 10, "w+")) && fprintf(f, "%d", 42) == 2 && (rewind(f), fscanf(f, "%d", (int *)&n) == 1) && n == 42 && !fclose(f));
	T(!fmemopen(m, 0, "r") && errno == EINVAL && !fmemopen(m, 5, "q") && errno == EINVAL);
	T((f = open_memstream(&p, &n)) && !fflush(f) && !n && !*p);
	for (int i = 0; i < 3000; i++) fprintf(f, "%d,", i);
	T(!fflush(f) && n == 13890 && strlen(p) == n && !strncmp(p + n - 5, "2999,", 5));
	// after a seek the size is where that is, & a gap is zeros
	T(!fseeko(f, 1, SEEK_SET) && fputc('X', f) == 'X' && !fflush(f) && n == 2 && p[1] == 'X' && !fseeko(f, 20000, SEEK_SET) && fputc('Y', f) == 'Y' && !fclose(f) && n == 20001 && !p[19999] && p[20000] == 'Y' && !p[n]);
	free(p);
	setlocale(LC_ALL, "C.UTF-8");
	wchar_t *w;
	T((f = open_wmemstream(&w, &n)) && fputws(L"aé€", f) >= 0 && fputwc(0x1f600, f) != WEOF && ftell(f) == 4 && !fclose(f) && n == 4 && !wcscmp(w, L"aé€\U0001f600"));
	free(w);
	T(!ftrylockfile(stdout));
	funlockfile(stdout);

	// a locale_t's own characters
	setlocale(LC_ALL, "C");
	locale_t c = newlocale(LC_ALL_MASK, "C", 0), u = newlocale(LC_CTYPE_MASK, "C.UTF-8", 0);
	T(c && u && !newlocale(LC_ALL_MASK, "fr_FR", 0) && errno == ENOENT && !newlocale(LC_ALL_MASK, NULL, 0) && errno == EINVAL);
	T(!strcmp(nl_langinfo_l(CODESET, u), "UTF-8") && !strcmp(nl_langinfo_l(CODESET, c), "ASCII") && !strcmp(getlocalename_l(LC_CTYPE, u), "C.UTF-8") && !strcmp(getlocalename_l(LC_TIME, u), "C") && !strcmp(getlocalename_l(LC_CTYPE, LC_GLOBAL_LOCALE), "C"));
	T(uselocale(0) == LC_GLOBAL_LOCALE && uselocale(u) == LC_GLOBAL_LOCALE && MB_CUR_MAX == 4 && mblen("é", 2) == 2 && !strcmp(setlocale(LC_ALL, NULL), "C"));
	// setlocale waits for the thread's own to go
	T(setlocale(LC_ALL, "C") && MB_CUR_MAX == 4 && uselocale(LC_GLOBAL_LOCALE) == u && MB_CUR_MAX == 1 && setlocale(LC_ALL, "C.UTF-8") && uselocale(c) && MB_CUR_MAX == 1 && uselocale(LC_GLOBAL_LOCALE) == c && MB_CUR_MAX == 4);
	locale_t d = duplocale(LC_GLOBAL_LOCALE), e = newlocale(LC_TIME_MASK, "C", d);
	T(!strcmp(nl_langinfo_l(CODESET, e), "UTF-8"));
	freelocale(e);
	T(toupper_l('a', c) == 'A' && !isdigit_l('a', c) && towupper_l(L'é', u) == L'É' && iswctype_l('5', wctype_l("digit", c), c) && !strcasecmp_l("aB", "Ab", c) && !strncasecmp_l("aBx", "Aby", 2, c) && strcoll_l("a", "b", c) < 0 && !strcmp(strerror_l(ENOENT, c), strerror(ENOENT)));
	T(strfmon_l(b, 99, c, "%n", 1.5) == 4 && strftime_l(b, 99, "%Y", &(struct tm){ .tm_year = 100 }, c) == 4 && !strcmp(b, "2000") && !strcmp(gettext_l("x", c), "x") && strxfrm_l(b, "abc", 99, c) == 3 && wcsxfrm_l((wchar_t *)b, L"ab", 9, c) == 2);

	wchar_t ws[10];
	T(!wcscasecmp(L"ÉAb", L"éaB") && wcscasecmp(L"a", L"B") < 0 && !wcsncasecmp(L"abX", L"ABy", 2) && wcscasecmp_l(L"b", L"A", c) > 0 && !wcsncasecmp_l(L"a", L"B", 0, c));
	T(wcpcpy(ws, L"abc") == ws + 3 && wcpncpy(ws, L"xy", 5) == ws + 2 && !ws[4] && wcpncpy(ws, L"wxyz", 2) == ws + 2);
	T(wcslcpy(ws, L"abcdef", 4) == 6 && !wcscmp(ws, L"abc") && wcslcat(ws, L"defg", 6) == 7 && !wcscmp(ws, L"abcde") && wcslcpy(ws, L"zz", 0) == 2);
	mbstate_t st = {0};
	const char *s = "aé€z";
	T(mbsnrtowcs(ws, &s, 5, 9, &st) == 2 && ws[1] == L'é' && *(s - 1) == '\x82' && mbsnrtowcs(ws, &s, 9, 9, &st) == 2 && ws[0] == L'€' && ws[1] == 'z' && !s);
	const wchar_t *q = L"é€z";
	T(wcsnrtombs(b, &q, 2, 99, NULL) == 5 && !memcmp(b, "é€", 5) && *q == 'z' && wcsnrtombs(b, &q, 9, 99, NULL) == 1 && !q);
	T(wcswidth(L"a漢b", 9) == 4 && wcswidth(L"a漢b", 1) == 1 && wcswidth(L"\a", 1) == -1);

	T(inet_pton(AF_INET, "192.168.1.20", b) == 1 && !memcmp(b, "\xc0\xa8\x01\x14", 4) && inet_ntop(AF_INET, "\x7f\0\0\x01", b, 99) && !strcmp(b, "127.0.0.1"));
	T(!inet_pton(AF_INET, "1.2.3", b) && !inet_pton(AF_INET, "1.2.3.256", b) && !inet_pton(AF_INET, "1.2.3.04", b) && !inet_pton(AF_INET, "1.2.3.4 ", b) && inet_pton(77, "1", b) == -1 && errno == EAFNOSUPPORT);
	T(!inet_ntop(AF_INET, "\x7f\0\0\x01", b, 9) && errno == ENOSPC && htonl(1) == 0x1000000 && ntohs(0x1234) == 0x3412);
	T(!strcmp(v6("::"), "::") && !strcmp(v6("::1"), "::1") && !strcmp(v6("1::"), "1::") && !strcmp(v6("2001:DB8:0:0:1:0:0:1"), "2001:db8::1:0:0:1") && !strcmp(v6("1:0:3:4:5:6:7:8"), "1:0:3:4:5:6:7:8"));
	T(!strcmp(v6("::ffff:1.2.3.4"), "::ffff:1.2.3.4") && !strcmp(v6("1:2:3:4:5:6:1.2.3.4"), "1:2:3:4:5:6:102:304") && !strcmp(v6("fe80::1:0:0:0"), "fe80::1:0:0:0"));
	T(!strcmp(v6("1:2"), "no") && !strcmp(v6(":1::"), "no") && !strcmp(v6("1::2::3"), "no") && !strcmp(v6("1:2:3:4:5:6:7:8:9"), "no") && !strcmp(v6("1:"), "no") && !strcmp(v6(":::"), "no") && !strcmp(v6("12345::"), "no") && !strcmp(v6(""), "no") && !strcmp(v6("1:2:3:4:5:6:7::8"), "no"));

	errno = 0;
	T(sysconf(_SC_ASYNCHRONOUS_IO) == -1 && !errno && sysconf(9999) == -1 && errno == EINVAL && sysconf(_SC_VERSION) == _POSIX_VERSION && sysconf(_SC_NSIG) == NSIG_MAX);
	T(confstr(_CS_PATH, b, 99) == 5 && !strcmp(b, "/bin") && confstr(_CS_PATH, b, 3) == 5 && !strcmp(b, "/b") && !confstr(9999, NULL, 0) && errno == EINVAL);
	errno = 0;
	T(pathconf("/", _PC_ASYNC_IO) == -1 && !errno && pathconf("/", 999) == -1 && errno == EINVAL && pathconf("nosuch", _PC_NAME_MAX) == -1 && errno == ENOENT && fpathconf(99, _PC_NAME_MAX) == -1 && errno == EBADF);
	T(!gethostname(b, 99) && !strcmp(b, "waxos") && gethostname(b, 3) == -1 && !strcmp(getlogin(), "root") && !getlogin_r(b, 99) && getlogin_r(b, 4) == ERANGE);
	gid_t g[4];
	T(getgroups(0, NULL) == 1 && getgroups(4, g) == 1 && !g[0] && getgroups(-1, g) == -1 && !setuid(0) && setuid(5) == -1 && errno == EINVAL && !setegid(0));
	clockid_t k;
	struct timespec t = {0};
	T(!clock_getcpuclockid(0, &k) && !clock_gettime(k, &t) && clock_getcpuclockid(999999, &k) == ESRCH && clock_settime(CLOCK_REALTIME, &t) == -1 && errno == EPERM && clock_settime(CLOCK_MONOTONIC, &t) == -1 && errno == EINVAL);
	char tmp[] = "tXXXXXX";
	int fd = mkostemp(tmp, O_CLOEXEC);
	T(fd >= 0 && fcntl(fd, F_GETFD) == FD_CLOEXEC && !unlink(tmp) && !setenv("V", "1", 1) && !strcmp(secure_getenv("V"), "1"));
	T(sizeof TMAGIC == TMAGLEN && DIRTYPE == '5' && C_ISREG == 0100000 && !strcmp(MAGIC, "070707"));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c
ok 0 'all right\n' ./t
# getconf has to agree with sysconf, pathconf & confstr, for all names unistd.h has. _UPE & _CHAR_TERM are for other layers to say
awk 'BEGIN { print "#include <stdio.h>\n#include <unistd.h>\nstatic char b[99];\nstatic void put(const char *n, long v) { printf(v == -1 ? \"%s undefined\\n\" : \"%s %ld\\n\", n, v); }\nint main(void) {" }
/^#define _SC_/ && !/_(CLK_TCK|GET.*_SIZE_MAX|NSIG|2_UPE|2_CHAR_TERM) / {
	n = substr($2, 5)
	if (n ~ /^2_/) n = "_POSIX" n
	else if (n ~ /^XOPEN/) n = "_" n
	else if (n ~ /^THREAD_(.*_MAX|DESTRUCTOR_ITERATIONS|STACK_MIN)$/) n = "P" n
	else if (n !~ /^(NPROC|PAGE)|[^L]_MAX$/) n = "_POSIX_" n
	printf "put(\"%s\", sysconf(%s));\n", n, $2
}
/^#define _PC_/ {
	n = substr($2, 5)
	if (n == "2_SYMLINKS") n = "POSIX" n
	else if (n ~ /^(ALLOC|REC)_/) n = "POSIX_" n
	else if (n !~ /BITS$|_MAX|^PIPE|INPUT|CANON/) n = "_POSIX_" n
	printf "put(\"%s /\", pathconf(\"/\", %s));\n", n, $2
}
/^#define _CS_/ { printf "confstr(%s, b, sizeof b);\nprintf(\"%s %%s\\n\", b);\n", $2, substr($2, 5) }
END { print "}" }' /usr/include/unistd.h >c.c
ok 0 '' c17 -o c c.c
./c >c.out
while read -r n v; do
	case $v in /*' '*) p=/ ;; *) p= ;; esac
	echo "$n${p:+ /} $(getconf $n $p)"
done <c.out >c.got
ok 0 '' diff c.out c.got
ok 0 '' test $(wc -l <c.out) -gt 150
