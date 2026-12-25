// printf & scanf, for stdio.c & wchar.c
#include "wax.h"
#include <string.h>
#include <stdlib.h>
#include <ctype.h>
#include <limits.h>

typedef struct { Put put; void *p; int n; } Out;

static void out(Out *o, const char *s, int n) {
	if (n <= 0) return;
	if (o->n >= 0) o->n = o->n > INT_MAX - n ? -1 : o->n + n;
	o->put(o->p, s, n);
}
static void pad(Out *o, char c, int n) {
	char b[64];
	if (n <= 0) return;
	memset(b, c, n < 64 ? n : 64);
	for (; n > 64; n -= 64) out(o, b, 64);
	out(o, b, n);
}

enum { LEFT = 1, PLUS = 2, SPACE = 4, ALT = 8, ZERO = 16 };

// pre, then zeros, then s, to fill w
static void field(Out *o, int fl, int w, const char *pre, int zeros, const char *s, int n) {
	int np = strlen(pre), sp = w - np - zeros - n;
	if (!(fl & LEFT)) pad(o, ' ', sp);
	out(o, pre, np);
	pad(o, '0', zeros);
	out(o, s, n);
	if (fl & LEFT) pad(o, ' ', sp);
}

static void floating(Out *o, double v, int c, int fl, int w, int prec) {
	char pre[4], *b = NULL, exp[12];
	int np = 0, up = isupper(c), k = tolower(c);
	if (bitsof(v) >> 63) { pre[np++] = '-'; v = -v; }
	else if (fl & (PLUS | SPACE)) pre[np++] = fl & PLUS ? '+' : ' ';
	pre[np] = 0;
	if (v != v || v == __builtin_inf()) {
		field(o, fl, w, pre, 0, v != v ? up ? "NAN" : "nan" : up ? "INF" : "inf", 3);
		return;
	}
	if (k == 'a') {
		unsigned long long m = bitsof(v);
		int e = m >> 52 & 2047;
		m &= 0xfffffffffffffull;
		if (e) { m |= 1ull << 52; e -= 1023; } else if (m) e = -1022;
		if (prec >= 0 && prec < 13) {
			int s = 52 - prec * 4;
			unsigned long long half = 1ull << (s - 1), low = m & ((half << 1) - 1);
			m >>= s;
			if (low > half || (low == half && m & 1)) m++;
			m <<= s;
		}
		const char *hex = up ? "0123456789ABCDEF" : "0123456789abcdef";
		char d[20];
		int n = 0;
		for (int i = 0; i < 14; i++) d[n++] = hex[m >> (52 - i * 4) & 15];
		while (prec < 0 && n > 1 && d[n - 1] == '0') n--;
		if (prec >= 0 && prec < 13) n = prec + 1;
		int en = 0, zeros = prec > 13 ? prec - 13 : 0, x = e < 0 ? -e : e;
		do exp[11 - en++] = '0' + x % 10; while (x /= 10);
		exp[11 - en++] = e < 0 ? '-' : '+';
		exp[11 - en++] = up ? 'P' : 'p';
		pre[np++] = '0';
		pre[np++] = up ? 'X' : 'x';
		int dot = n > 1 || zeros || fl & ALT, fill = w - np - n - dot - zeros - en;
		if (!(fl & (LEFT | ZERO))) pad(o, ' ', fill);
		out(o, pre, np);
		if ((fl & (LEFT | ZERO)) == ZERO) pad(o, '0', fill);
		out(o, d, 1);
		out(o, ".", dot);
		out(o, d + 1, n - 1);
		pad(o, '0', zeros);
		out(o, exp + 12 - en, en);
		if (fl & LEFT) pad(o, ' ', fill);
		return;
	}
	if (prec < 0) prec = 6;
	char digits[DIGITS + 16];
	b = digits;
	int point, n, g = k == 'g', zeros = 0;
	if (g && !prec) prec = 1;
	// a double has at most 1074 digits after the point, so the rest are zeros
	int most = prec > 1100 ? 1100 : prec;
	n = __digits(v, k == 'e' ? most + 1 : most, k == 'f', b, &point);
	if (!g) zeros = prec - most;
	if (g) {
		int x = v == 0 ? 0 : point - 1;
		if (fl & ALT) zeros = prec - most;
		else while (n > 1 && b[n - 1] == '0') n--;
		k = x < -4 || x >= prec ? 'e' : 'f';
	}
	int en = 0, whole, frac, lead = 0;
	if (k == 'e') {
		int e = v == 0 ? 0 : point - 1, x = e < 0 ? -e : e;
		do exp[11 - en++] = '0' + x % 10; while (x /= 10);
		if (en < 2) exp[11 - en++] = '0';
		exp[11 - en++] = e < 0 ? '-' : '+';
		exp[11 - en++] = up ? 'E' : 'e';
		whole = 1;
		frac = n - 1;
	} else if (point > 0) {
		// %g may have dropped zeros before the point
		while (n < point) b[n++] = '0';
		whole = point;
		frac = n - point;
	} else {
		whole = 0;
		lead = -point;
		frac = n;
		if (!g && lead >= most) { lead = most; frac = b[0] == '0' ? 0 : frac; if (frac) lead = most - frac; }
		else if (g && v == 0) { lead = frac = 0; }
	}
	int dot = frac + lead + zeros > 0 || fl & ALT;
	int fill = w - np - (whole ? whole : 1) - dot - lead - frac - zeros - en;
	if (!(fl & (LEFT | ZERO))) pad(o, ' ', fill);
	out(o, pre, np);
	if ((fl & (LEFT | ZERO)) == ZERO) pad(o, '0', fill);
	if (whole) out(o, b, whole); else out(o, "0", 1);
	out(o, ".", dot);
	pad(o, '0', lead);
	out(o, b + whole, frac);
	pad(o, '0', zeros);
	out(o, exp + 12 - en, en);
	if (fl & LEFT) pad(o, ' ', fill);
}

static int number(const char **f) {
	int n = 0;
	for (; isdigit((unsigned char)**f); (*f)++) n = n > (INT_MAX - 9) / 10 ? INT_MAX : n * 10 + **f - '0';
	return n;
}

int __mbglobal = 1;
_Thread_local int __mbmine;
int __mbmax(void) { return __mbmine ? __mbmine : __mbglobal; }
// c in the locale's bytes
int __putwc(char *s, unsigned c) {
	if (__mbmax() == 1) {
		if (c != WIDE(c & 255)) { errno = EILSEQ; return -1; }
		s[0] = c;
		return 1;
	}
	if (c < 0x80) { s[0] = c; return 1; }
	if (c < 0x800) { s[0] = 0xc0 | c >> 6; s[1] = 0x80 | (c & 63); return 2; }
	if (c - 0xd800 < 0x800 || c > 0x10ffff) { errno = EILSEQ; return -1; }
	if (c < 0x10000) { s[0] = 0xe0 | c >> 12; s[1] = 0x80 | (c >> 6 & 63); s[2] = 0x80 | (c & 63); return 3; }
	s[0] = 0xf0 | c >> 18; s[1] = 0x80 | (c >> 12 & 63); s[2] = 0x80 | (c >> 6 & 63); s[3] = 0x80 | (c & 63);
	return 4;
}

// Each arg takes 8 bytes, so the n-th is easy to find for %n$
int __format(Put put, void *p, const char *f, va_list ap) {
	Out o = { put, p, 0 };
	va_list first = ap;
	for (;;) {
		const char *s = f;
		while (*f && *f != '%') f++;
		out(&o, s, f - s);
		if (!*f) return o.n < 0 ? (errno = EOVERFLOW, -1) : o.n;
		s = f++;
		va_list *arg = &ap, at;
		const char *q = f;
		int n = number(&q);
		if (n && *q == '$') { f = q + 1; at = first + (n - 1) * 8; arg = &at; }
		int fl = 0, w = 0, prec = -1;
		for (;; f++) {
			if (*f == '-') fl |= LEFT;
			else if (*f == '+') fl |= PLUS;
			else if (*f == ' ') fl |= SPACE;
			else if (*f == '#') fl |= ALT;
			else if (*f == '0') fl |= ZERO;
			else break;
		}
		for (int i = 0; i < 2; i++) {
			int v;
			if (i && *f != '.') break;
			if (i) f++;
			if (*f == '*') {
				f++;
				q = f;
				n = number(&q);
				if (n && *q == '$') { f = q + 1; va_list a = first + (n - 1) * 8; v = va_arg(a, int); }
				else v = va_arg(ap, int);
				if (!i && v < 0) { fl |= LEFT; v = -v; }
			} else v = number(&f);
			if (i) prec = v; else w = v;
		}
		int l = 0; // 1 long long, 2 long, -1 short, -2 char
		for (;; f++) {
			if (*f == 'l') l = l == 2 ? 1 : 2;
			else if (*f == 'h') l = l == -1 ? -2 : -1;
			else if (*f == 'j') l = 1;
			else if (*f == 'z' || *f == 't') l = 2;
			else if (*f != 'L') break;
		}
		int c = *f++;
		switch (c) {
		case '%': out(&o, "%", 1); break;
		case 'd': case 'i': case 'u': case 'o': case 'x': case 'X': case 'p': {
			unsigned long long v;
			const char *pre = "";
			char b[24], *e = b + sizeof b, *d = e;
			if (c == 'd' || c == 'i') {
				long long x = l == 1 ? va_arg(*arg, long long) : va_arg(*arg, int);
				if (l == -1) x = (short)x;
				if (l == -2) x = (signed char)x;
				v = x < 0 ? -(unsigned long long)x : x;
				pre = x < 0 ? "-" : fl & PLUS ? "+" : fl & SPACE ? " " : "";
			} else {
				v = l == 1 ? va_arg(*arg, unsigned long long) : va_arg(*arg, unsigned);
				if (l == -1) v = (unsigned short)v;
				if (l == -2) v = (unsigned char)v;
			}
			unsigned long long was = v;
			if (c == 'p') { fl |= ALT; c = 'x'; }
			const char *hex = c == 'X' ? "0123456789ABCDEF" : "0123456789abcdef";
			if (c == 'x' || c == 'X') for (; v; v >>= 4) *--d = hex[v & 15];
			else if (c == 'o') for (; v; v >>= 3) *--d = '0' + (v & 7);
			else {
				for (; v >> 32; v /= 10) *--d = '0' + v % 10;
				for (unsigned x = v; x; x /= 10) *--d = '0' + x % 10;
			}
			if (fl & ALT && was) {
				if (c == 'x') pre = "0x";
				if (c == 'X') pre = "0X";
			}
			n = e - d;
			if (fl & ALT && c == 'o' && prec <= n) prec = n + 1;
			int z = prec < 0 ? !n : prec > n ? prec - n : 0;
			if (prec < 0 && (fl & (ZERO | LEFT)) == ZERO && w > n + (int)strlen(pre)) z = w - n - strlen(pre);
			field(&o, fl, w, pre, z, d, n);
			break;
		}
		case 'C': l = 2; // fallthrough
		case 'c': {
			char b[4];
			int v = va_arg(*arg, int), n = 1;
			if (l == 2) { if ((n = __putwc(b, v)) < 0) return -1; }
			else b[0] = v;
			field(&o, fl, w, "", 0, b, n);
			break;
		}
		case 'S': l = 2; // fallthrough
		case 's':
			if (l == 2) {
				const wchar_t *ws = va_arg(*arg, wchar_t *);
				if (!ws) ws = L"(null)";
				char b[4];
				int n = 0, k, i = 0;
				for (; (prec < 0 || n < prec) && ws[i]; i++, n += k) {
					if ((k = __putwc(b, ws[i])) < 0) return -1;
					if (prec >= 0 && n + k > prec) break;
				}
				if (!(fl & LEFT)) pad(&o, ' ', w - n);
				for (int j = 0; j < i; j++) { k = __putwc(b, ws[j]); out(&o, b, k); }
				if (fl & LEFT) pad(&o, ' ', w - n);
			} else {
				const char *t = va_arg(*arg, char *);
				if (!t) t = "(null)";
				field(&o, fl, w, "", 0, t, prec < 0 ? strlen(t) : strnlen(t, prec));
			}
			break;
		case 'n':
			if (l == 1) *va_arg(*arg, long long *) = o.n;
			else if (l == -1) *va_arg(*arg, short *) = o.n;
			else if (l == -2) *va_arg(*arg, signed char *) = o.n;
			else *va_arg(*arg, int *) = o.n;
			break;
		case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case 'a': case 'A':
			floating(&o, va_arg(*arg, double), c, fl, w, prec);
			break;
		default:
			// not a conversion, so it's shown as it is
			if (!c) f--;
			out(&o, s, f - s);
		}
	}
}

typedef struct { In *in; int c; } Last;
static int nextin(void *p) {
	Last *l = p;
	return l->c = l->in->get(l->in->p);
}

int __scan(In *in, const char *f, va_list ap) {
	int done = 0, n = 0, c = 0;
	va_list first = ap;
	for (; *f; f++) {
		if (isspace((unsigned char)*f)) {
			while (isspace(c = in->get(in->p))) n++;
			in->unget(in->p, c);
			continue;
		}
		if (*f != '%' || f[1] == '%') {
			if (*f == '%') {
				f++;
				while (isspace(c = in->get(in->p))) n++;
			} else c = in->get(in->p);
			if (c != (unsigned char)*f) { in->unget(in->p, c); goto stop; }
			n++;
			continue;
		}
		f++;
		const char *q = f;
		int k = number(&q);
		va_list *arg = &ap, at;
		if (k && *q == '$') { f = q + 1; at = first + (k - 1) * 8; arg = &at; }
		int skip = *f == '*' ? f++, 1 : 0, w = number(&f), l = 0;
		for (;; f++) {
			if (*f == 'l') l = l == 2 ? 1 : 2;
			else if (*f == 'h') l = l == -1 ? -2 : -1;
			else if (*f == 'j' || *f == 'L') l = 1;
			else if (*f == 'z' || *f == 't') l = 0;
			else break;
		}
		int t = *f;
		if (t == 'n') {
			if (skip) continue;
			if (l == 1) *va_arg(*arg, long long *) = n;
			else if (l == -1) *va_arg(*arg, short *) = n;
			else if (l == -2) *va_arg(*arg, signed char *) = n;
			else *va_arg(*arg, int *) = n;
			continue;
		}
		if (t != 'c' && t != 'C' && t != '[') {
			while (isspace(c = in->get(in->p))) n++;
			in->unget(in->p, c);
		}
		if (t == 'C' || t == 'S') l = 2;
		if (t == 'c' || t == 'C' || t == 's' || t == 'S' || t == '[') {
			unsigned char set[256];
			memset(set, t != '[', 256);
			if (t == 's' || t == 'S') for (int i = 0; i < 256; i++) set[i] = !isspace(i);
			if (t == '[') {
				f++;
				int not = *f == '^' ? f++, 1 : 0;
				memset(set, not, 256);
				const char *b = f;
				for (; *f && (*f != ']' || f == b); f++) {
					int x = (unsigned char)*f, y = x;
					if (f[1] == '-' && f[2] && f[2] != ']') { y = (unsigned char)f[2]; f += 2; }
					for (; x <= y; x++) set[x] = !not;
				}
			}
			int one = t == 'c' || t == 'C', got = 0;
			if (!w) w = one ? 1 : INT_MAX;
			char *s = NULL;
			wchar_t *ws = NULL, wc = 0;
			int left = 0;
			if (!skip) { if (l == 2) ws = va_arg(*arg, wchar_t *); else s = va_arg(*arg, char *); }
			while (got < w && (c = in->get(in->p)) >= 0) {
				if (!set[c]) break;
				n++;
				if (l == 2) {
					// wide characters are counted, not bytes
					if (__mbmax() == 1) wc = WIDE(c);
					else if (left) { wc = wc << 6 | (c & 63); left--; }
					else if (c < 0xc0) wc = c;
					else { left = c < 0xe0 ? 1 : c < 0xf0 ? 2 : 3; wc = c & (0x3f >> left); }
					if (left) continue;
					if (ws) *ws++ = wc;
				} else if (s) *s++ = c;
				got++;
			}
			if (got < w) in->unget(in->p, c);
			if (!got || (one && got < w)) goto stop;
			if (!one) { if (s) *s = 0; if (ws) *ws = 0; }
			if (!skip) done++;
			continue;
		}
		if (!w) w = INT_MAX;
		if (strchr("aAeEfFgG", t) && t) {
			Last last = { in, 0 };
			int took, read;
			double v = __readnum(nextin, &last, w, l == 0, &took, &read);
			// one character can be put back. When the number ended before that, it doesn't match
			if (read - 1 <= w && last.c >= 0 && took < read) {
				if (read - 1 < w || took < w) in->unget(in->p, last.c);
			}
			c = last.c;
			if (!took || took < read - 1) goto stop;
			n += took;
			if (skip) continue;
			if (l) *va_arg(*arg, double *) = v; else *va_arg(*arg, float *) = v;
			done++;
			continue;
		}
		int base = t == 'd' || t == 'u' ? 10 : t == 'i' ? 0 : t == 'o' ? 8 : t == 'x' || t == 'X' || t == 'p' ? 16 : -1;
		if (base < 0) return done;
		unsigned long long v = 0;
		int neg = 0, any = 0, used = 0;
		#define NEXT() (used < w ? (used++, c = in->get(in->p)) : (used++, c = -2))
		NEXT();
		if (c == '-' || c == '+') { neg = c == '-'; NEXT(); }
		if (c == '0' && (base == 0 || base == 16)) {
			any = 1;
			NEXT();
			if ((c | 32) == 'x' && c >= 0) { base = 16; any = 0; NEXT(); }
			else if (!base) base = 8;
		}
		if (!base) base = 10;
		for (; c >= 0; NEXT()) {
			int d = isdigit(c) ? c - '0' : isalpha(c) ? (c | 32) - 'a' + 10 : 99;
			if (d >= base) break;
			any = 1;
			v = v * base + d;
		}
		if (c != -2) in->unget(in->p, c);
		n += used - 1;
		if (!any) goto stop;
		if (neg) v = -v;
		if (skip) continue;
		if (l == 1) *va_arg(*arg, long long *) = v;
		else if (l == -1) *va_arg(*arg, short *) = v;
		else if (l == -2) *va_arg(*arg, signed char *) = v;
		else *va_arg(*arg, int *) = v;
		done++;
	}
	return done;
stop:
	return !done && c < 0 ? -1 : done;
}
