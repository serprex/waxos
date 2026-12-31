cat >t.c <<'X'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <errno.h>
#include <locale.h>
#include <ctype.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <wchar.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
static int bad;
#define T(e) do if (!(e)) { printf("line %d: %s\n", __LINE__, #e); bad = 1; } while (0)
#define P(want, ...) do { char b_[200]; snprintf(b_, sizeof b_, __VA_ARGS__); if (strcmp(b_, want)) { printf("line %d: %s, not %s\n", __LINE__, b_, want); bad = 1; } } while (0)
extern char **environ;
static int cmp(const void *a, const void *b) { return *(int *)a - *(int *)b; }
static volatile int got;
static void handler(int s) { got = s; }
static int near(double a, double b) { return fabs(a - b) <= 1e-14 * fabs(b); }

int main(int argc, char **argv) {
	P("3.142 1.234568e+04 1e+100 0.0001", "%.3f %e %g %g", 3.14159, 12345.678, 1e100, 0.0001);
	P("    0.6667|1.5       |+5|-0042|ff|010", "%10.4g|%-10g|%+d|%05d|%x|%#o", 2.0 / 3, 1.5, 5, -42, 255, 8);
	P("a|         b|c    |de|x|%|0x10", "%s|%10s|%-5s|%.2s|%c|%%|%p", "a", "b", "c", "defg", 'x', (void *)16);
	P("-9223372036854775808 18446744073709551615", "%lld %llu", -9223372036854775807ll - 1, -1ull);
	P("0x1.999999999999ap-4 inf nan -0", "%a %g %g %g", 0.1, INFINITY, NAN, -0.0);
	P("4.94066e-324 1.7976931348623157e+308 0.30000000000000004", "%g %.17g %.17g", 5e-324, 1.7976931348623157e308, 0.1 + 0.2);
	P("2 4 0.5 2.500000", "%.0f %.0f %s %f", 2.5, 3.5, "0.5", 2.5);
	P("b a", "%2$s %1$s", "a", "b");
	char *e, s[40], *m;
	T(strtod("0x1.8p3", &e) == 12 && !*e && strtod("1e-400", NULL) == 0 && errno == ERANGE);
	T(strtod("infinit", &e) > 1e308 && !strcmp(e, "init") && strtod("in", &e) == 0 && !strcmp(e, "in") && strtod("-na", &e) == 0 && *e == '-');
	T(strtod("2.2250738585072011e-308", NULL) == 2.225073858507201e-308 && strtof("16777217", NULL) == 16777216);
	errno = 0;
	T(strtol("-0x1f", NULL, 0) == -31 && strtoul("777", NULL, 8) == 511 && !errno && strtol("99999999999", NULL, 10) == 2147483647 && errno == ERANGE);
	int a = 0, b = 0, list[] = { 5, 3, 9, 1 };
	double d;
	T(sscanf("12 abc 0x1f 2.5e1z", "%d %39s %i %lf", &a, s, &b, &d) == 4 && a == 12 && b == 31 && d == 25 && !strcmp(s, "abc"));
	T(sscanf("ab-12", "%3[a-c]-%n%2d", s, &a, &b) == 2 && a == 3 && b == 12);
	qsort(list, 4, sizeof *list, cmp);
	T(list[0] == 1 && list[3] == 9 && *(int *)bsearch(&(int){ 5 }, list, 4, sizeof *list, cmp) == 5);
	m = malloc(100);
	memset(m, 'a', 99);
	m[99] = 0;
	m = realloc(m, 3000000);
	T(strlen(m) == 99 && !malloc(0x7fffffff));
	free(m);
	T((m = malloc(40 << 20)));
	free(m);
	for (int i = 1; i < 2000; i++) { char *p = malloc(i * 7 % 900 + 1); memset(p, i, i * 7 % 900 + 1); if (i % 3) free(p); }
	strcpy(s, "a,b;;c");
	T(!strcmp(strtok(s, ",;"), "a") && !strcmp(strtok(NULL, ",;"), "b") && !strcmp(strtok(NULL, ",;"), "c") && !strtok(NULL, ",;"));
	T(!strcmp(strstr("hello", "ll"), "llo") && strspn("aab", "a") == 2 && strcmp("a", "\x80") < 0 && !strncmp("abc", "abd", 2));
	memmove(strcpy(s, "abcdef") + 1, s, 5);
	T(!strcmp(s, "aabcde") && isalpha('x') && !isdigit('x') && toupper('b') == 'B');
	T(near(sin(1), 0.8414709848078965) && near(pow(2, 0.5), sqrt(2)) && log10(1000) == 3 && near(tgamma(5.5), 52.34277778455352));
	T(near(erf(0.5), 0.5204998778130465) && near(cbrt(27), 3) && fmod(-7, 3) == -1 && round(-2.5) == -3 && rint(2.5) == 2);
	T(frexp(10, &a) == 0.625 && a == 4 && ldexp(0.625, 4) == 10 && fma(0.1, 10, -1) == 5.551115123125783e-17 && near(hypot(3e200, 4e200), 5e200));
	T(fma(1e300, 1e300, -INFINITY) == -INFINITY && fma(-1e300, 1e300, INFINITY) == INFINITY && isnan(fma(INFINITY, 1, -INFINITY)) && fmaf(1, 1, -INFINITY) == -INFINITY);
	T(near(erfc(1), 0.15729920705028513) && near(erfc(5), 1.5374597944280349e-12) && near(erfc(26), 5.6631924088561432e-296));
	errno = 0;
	T(isnan(sqrt(-1)) && errno == EDOM && signbit(-0.0) && fpclassify(1e-310) == FP_SUBNORMAL && nextafter(1, 2) - 1 == 0x1p-52);
	double odd[] = { NAN, -NAN, INFINITY, -INFINITY, 0, -0.0, 1e-310, -1.7e308 }, *o = odd;
	for (int i = 0; i < 8; i++) {
		float f = odd[i];
		T(!!isnan(odd[i]) == (i < 2) && !!isinf(odd[i]) == (i == 2 || i == 3) && !!isfinite(odd[i]) == (i > 3));
		T(!!isnan(f) == (i < 2) && !!isinf(f) == (i == 2 || i == 3 || i == 7) && !!isfinite(f) == (i > 3 && i < 7));
	}
	T(isnan(*o++) && !isinf(*o++) && !isfinite(*o++) && o == odd + 3);
	signal(SIGTERM, handler);
	T(!raise(SIGTERM) && got == SIGTERM);
	time_t t = 1000000000;
	struct tm *g = gmtime(&t);
	T(strftime(s, sizeof s, "%Y-%m-%d %H:%M:%S %a %j", g) && !strcmp(s, "2001-09-09 01:46:40 Sun 252") && mktime(gmtime(&t)) == t);
	T(strftime(s, 25, "%c", g) == 24 && !strcmp(s, "Sun Sep  9 01:46:40 2001") && !strftime(s, 24, "%c", g) && !strftime(s, 0, "", g));
	char wide[200];
	T(strftime(wide, sizeof wide, "%A %B %C %D %e %g %G %I %p %r %R %s %u %U %V %w %W %y %Ez %Z%%%n%t", g) && !strcmp(wide, "Sunday September 20 09/09/01  9 01 2001 01 AM 01:46:40 AM 01:46 1000000000 7 36 36 0 36 01 +0000 UTC%\n\t"));
	struct tm day = { .tm_year = 121, .tm_mon = 0, .tm_mday = 3 };
	T(mktime(&day) == 1609632000 && strftime(s, sizeof s, "%G-W%V-%u %j", &day) && !strcmp(s, "2020-W53-7 003"));
	day = (struct tm){ .tm_year = 69, .tm_mon = -13, .tm_mday = 0 };
	T(mktime(&day) == -65923200 && day.tm_year == 67 && day.tm_mon == 10 && day.tm_mday == 30 && day.tm_wday == 4);
	T(setlocale(LC_ALL, "C.UTF-8") && mbstowcs((wchar_t[4]){ 0 }, "é", 4) == 1 && wcslen(L"abc") == 3 && wctomb(s, 0x20ac) == 3);
	T(time(NULL) > 1700000000);

	FILE *f = fopen("f", "w+");
	T(f && fprintf(f, "line 1\nline 2\n") == 14 && !fseek(f, 7, SEEK_SET) && fgets(s, sizeof s, f) && !strcmp(s, "line 2\n"));
	T(ftell(f) == 14 && fgetc(f) == EOF && feof(f) && ungetc('x', f) == 'x' && fgetc(f) == 'x' && !fclose(f));
	f = fopen("f", "a");
	T(fputs("more\n", f) >= 0 && !fclose(f));
	struct stat st;
	T(!stat("f", &st) && st.st_size == 19 && S_ISREG(st.st_mode) && stat("nosuch", &st) == -1 && errno == ENOENT);
	T(!mkdir("dir", 0755) && !chdir("dir") && !rename("../f", "g") && !symlink("g", "h") && readlink("h", s, sizeof s) == 1);
	DIR *dir = opendir(".");
	struct dirent *de;
	for (a = 0; (de = readdir(dir));) a += de->d_name[0] != '.';
	T(a == 2 && !closedir(dir) && !unlink("g") && !unlink("h") && !chdir("..") && !rmdir("dir"));
	T(!fopen("", "r") && errno == ENOENT && stat("", &st) && chdir(""));
	T(!strcmp(setlocale(LC_ALL, "C"), "C") && !strcmp(setlocale(LC_NUMERIC, NULL), "C"));
	int fds[2];
	T(!pipe(fds) && write(fds[1], "hi", 2) == 2 && !close(fds[1]) && read(fds[0], s, 9) == 2 && read(fds[0], s, 9) == 0 && !close(fds[0]));

	T(system("exit 3") >> 8 == 3 && !setenv("V", "val", 1) && !strcmp(getenv("V"), "val"));
	f = popen("echo $V; cat", "r");
	T(f && fgets(s, sizeof s, f) && !strcmp(s, "val\n") && !pclose(f));
	pid_t pid;
	posix_spawn_file_actions_t fa;
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_addopen(&fa, 1, "o", O_WRONLY | O_CREAT | O_TRUNC, 0644);
	T(!posix_spawnp(&pid, "echo", &fa, NULL, (char *[]){ "echo", "spawned", NULL }, environ) && waitpid(pid, &a, 0) == pid && WIFEXITED(a) && !WEXITSTATUS(a));
	f = fopen("o", "r");
	T(f && fgets(s, sizeof s, f) && !strcmp(s, "spawned\n") && !fclose(f));
	puts(bad ? "bad" : "all right");
	return bad;
}
X
ok 0 '' c17 -o t t.c -l m
ok 0 'all right\n' ./t </dev/null
printf '#include <stdlib.h>\nint main(void) { abort(); }\n' >ab.c
ok 0 '' c17 -o ab ab.c
ok 134 '' ./ab
printf '#include <assert.h>\nint main(void) { assert(1 == 2); }\n' >as.c
ok 0 '' c17 -o as as.c
bad 134 '' ./as
printf '#include <stdio.h>\nint main(void) { int c; while ((c = getchar()) != EOF) putchar(c); }\n' >cp.c
ok 0 '' c17 -o cp1 cp.c
printf 'a\nb' | ok 0 'a\nb' ./cp1
