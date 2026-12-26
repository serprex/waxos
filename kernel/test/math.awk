# What test.sh runs to compare the kernel's math with libm. Their last bit can differ, so not all digits are shown
# The sign of a NaN can too. So x is made without exp, as sin of a large one shows its last bit
function show(n, x, v, s) { s = sprintf("%s %.11g %.11g", n, x, v); gsub(/[-+]nan/, "nan", s); print s }
function all(x) {
	show("sin", x, sin(x)); show("cos", x, cos(x)); show("exp", x, exp(x)); show("log", x, log(x))
	show("exp", x * 745, exp(x * 745)); show("exp", x * 800, exp(x * 800))
}
function both(x, y) {
	show("pow " x, y, x ^ y); show("atan2 " x, y, atan2(x, y))
	if (y != 0) show("mod " x, y, x % y)
}
BEGIN {
	pi = atan2(0, -1)
	for (i = 0; i < 1000; i++) {
		x = (i * 0.61803398875 % 1 - 0.5) * 2 ^ (i % 58 - 29)
		y = (i * 0.7548776662 % 1) * 20 - 10
		show("sin", x, sin(x)); show("cos", x, cos(x)); show("exp", y, exp(y)); show("exp", y * 70, exp(y * 70))
		if (x > 0) show("log", x, log(x))
		both(x, y)
	}
	for (i = -8; i <= 8; i++) {
		show("sin", i, sin(i * pi / 4)); show("cos", i, cos(i * pi / 4))
		both(-3, i); both(2, i * 137); both(10, i); both(-2, i + 0.5); both(0.5, i * 130)
	}
	v[1] = 0; v[2] = -v[1]; v[3] = 1; v[4] = -1; v[5] = 2; v[6] = -2; v[7] = 0.5; v[8] = -0.5; v[9] = 3
	v[10] = 2 ^ 1024; v[11] = -v[10]; v[12] = log(-1)
	for (i = 1; i <= 12; i++) {
		all(v[i])
		for (j = 1; j <= 12; j++) both(v[i], v[j])
	}
}
