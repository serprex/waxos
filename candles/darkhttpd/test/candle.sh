# darkhttpd serves files to get.c, on this waxos's own 127.0.0.1
tools="$tools posix-c-dev" source= wants=net
build() {
	c17 -D _XOPEN_SOURCE=800 -o get get.c
	mkdir -p www/sub
	echo hello >www/a.txt
	echo "<p>sub" >www/sub/index.html
	echo secret >www/.dot
	awk "BEGIN { while (n++ < 100000) print n }" >www/big
	# 127.0.0.1 is waxos itself, so the port is free
	darkhttpd www --port 8080 --addr 127.0.0.1 --hide-dotfiles --log requests >log 2>&1 &
	n=0
	until ./get 8080 GET / >/dev/null 2>&1; do
		n=$((n + 1))
		[ $n -lt 200 ] || { cat log; exit 1; }
		sleep 0.1
	done
	get() { ./get 8080 "$@" | tr -d "\r"; }
	status() { get "$@" | sed -n "1s/^HTTP.1.1 \([0-9]*\) .*/\1/p"; }
	body() { get "$@" | sed "1,/^$/d"; }
	is() { [ "$1" = "$2" ] || { echo "wanted $2, got $1"; cat log; exit 1; }; }
	is "$(status GET /a.txt)" 200
	is "$(body GET /a.txt)" hello
	is "$(body HEAD /a.txt)" ""
	is "$(body GET /sub/)" "<p>sub"
	is "$(status GET /sub)" 301
	is "$(status GET /nope)" 404
	is "$(status GET /.dot)" 404
	is "$(status GET /../log)" 400
	is "$(status PUT /a.txt)" 501
	is "$(status GET /a.txt "Range: bytes=1-2")" 206
	is "$(body GET /a.txt "Range: bytes=1-2")" el
	get GET / | grep -q "href=\"a.txt\""
	since=$(get HEAD /a.txt | sed -n "s/^Last-Modified: //p")
	is "$(status GET /a.txt "If-Modified-Since: $since")" 304
	# more than one at once
	for i in 1 2 3 4; do body GET /big >big.$i & all="$all $!"; done
	wait $all
	for i in 1 2 3 4; do cmp www/big big.$i; done
	kill %1
	wait %1
	grep -q "^Requests: " log
	is "$(grep -c "GET /big HTTP/1.1\" 200" requests)" 4
	# those it cannot do say so
	for x in --syslog --chroot; do if darkhttpd www --port 0 $x >log 2>&1; then exit 1; fi; done
}
