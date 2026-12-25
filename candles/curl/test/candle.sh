# curl asks serve.c, over http & https. This makes no candle, but fails when curl does something wrong
version=1
tools='posix-xsi zlib mbedtls libcurl curl'
build() {
	c17 -o serve serve.c -l mbedtls
	c17 -o lib lib.c -l curl -l mbedtls -l z
	echo hello >hello
	# the same, by gzip
	printf '\037\213\010\000\000\000\000\000\000\003\313\110\315\311\311\347\002\000\040\060\072\066\006\000\000\000' >hello.gz
	awk 'BEGIN { while (n++ < 50000) print n }' >big
	year=$(date +%Y)
	all="$(./serve plain) $(./serve good good.pem $((year - 1)) $((year + 1))) $(./serve old old.pem 2020 2021)"
	trap 'kill $all' EXIT
	is() { [ "$1" = "$2" ] || { echo "wanted $2, got $1"; exit 1; }; }
	# get SERVER ARG ..
	get() { on=$1; shift; curl -sS -m 20 --unix-socket "$on" "$@"; }
	# fails STATUS SERVER ARG ..
	fails() { want=$1; shift; st=0; get "$@" >/dev/null 2>&1 || st=$?; is "$st" "$want"; }
	http=http://wax.test https=https://wax.test

	is "$(get plain $http/hello)" hello
	is "$(./lib plain $http/hello)" hello
	is "$(get plain -L $http/moved)" hello
	is "$(get plain -o /dev/null -w '%{http_code}' $http/moved)" 302
	is "$(get plain --compressed $http/hello.gz)" hello
	fails 22 plain -f $http/nope
	fails 7 nosuch $http/hello
	fails 1 plain ftp://wax.test/
	get plain $http/echo -d a=b -H 'X-Wax: wing' | tr -d '\r' >asked
	grep -qx 'POST /echo HTTP/1.1' asked
	grep -qx 'X-Wax: wing' asked
	is "$(tail -n 1 asked)" a=b
	is "$(get plain $http/echo -T hello | tail -n 1)" hello
	get plain -o big.http $http/big
	cmp big big.http

	is "$(get good --cacert good.pem --tlsv1.3 $https/hello)" hello
	is "$(get good --cacert good.pem --tls-max 1.2 $https/hello)" hello
	is "$(get good --cacert good.pem $https/echo -d a=b | tail -n 1)" a=b
	get good --cacert good.pem -o big.https $https/big
	cmp big big.https
	# one that isn't trusted, one for another name, & one that ended
	fails 60 good $https/hello
	fails 60 good --cacert good.pem https://robin.test/hello
	fails 60 old --cacert old.pem $https/hello
	is "$(get old -k $https/hello)" hello
}
