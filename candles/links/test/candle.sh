# links prints pages, from files, over http & https, shows them on the screen, & has its menus on a terminal
tools="$tools waxwing mbedtls" source= wants=net
build() {
	export HOME=/tmp
	links -dump page.html | diff page.txt -
	if links -dump nosuch.html 2>/dev/null; then echo "it read a file that is not there"; exit 1; fi
	deflate next.html >next.html.gz
	c17 -o serve serve.c
	./serve port sh answer.sh &
	n=0
	until [ -s port ]; do n=$((n + 1)); [ $n -lt 100 ]; sleep 0.1; done
	links -dump "http://127.0.0.1:$(cat port)/a?b=c" | grep -qx "   This is the next page."
	wait $!
	grep -qx "GET /a?b=c HTTP/1.1" asked
	https
	menus
	screen
}
# It gets a page over https, & none whose certificate is bad. Its list of roots is a file of its own, so it runs in a box here whose root has ours.
# There example.com is this computer too, so nothing goes outside
https() {
	c17 -D _XOPEN_SOURCE=800 -o tls tls.c -l mbedtls
	./tls
	mkdir -p r/bin r/etc/ssl
	cp /bin/links r/bin/
	cp /etc/passwd r/etc/
	cp ca.pem r/etc/ssl/cert.pem
	printf '127.0.0.1 localhost\n127.0.0.1 example.com\n' >r/etc/hosts
	cp -R r mozilla
	cp /etc/ssl/cert.pem mozilla/etc/ssl/
	port=4430 servers= pages=
	for v in 2 3; do
		serve good
		page r localhost:$port 0 "This is the next page"
		page r 127.0.0.1:$port 0 "This is the next page"
		page mozilla localhost:$port 1 "Invalid certificate"
		serve other
		page r localhost:$port 1 "Invalid certificate"
		page r 127.0.0.1:$port 1 "Invalid certificate"
		serve old
		page r localhost:$port 1 "Invalid certificate"
		serve self
		page r localhost:$port 1 "Invalid certificate"
	done
	./tls 443 example 3 &
	servers="$servers $!"
	page r example.com 0 "This is the next page"
	page mozilla example.com 1 "Invalid certificate"
	for p in $pages; do wait $p; done
	kill $servers
}
# serve NAME: a server with that certificate, on the next port
serve() {
	port=$((port + 1))
	./tls $port $1 $v &
	servers="$servers $!"
}
# page ROOT HOST STATUS TEXT: the page there, or what's said instead, has TEXT. All are asked for at once, & again while a server starts
page() {
	(
		out=$1.$2 n=0
		while :; do
			st=0
			timeout 60 box -r -n -d . $1 links -dump https://$2/ >$out 2>&1 || st=$?
			n=$((n + 1))
			grep -q "Connection refused" $out && [ $n -lt 50 ] || break
			sleep 0.1
		done
		[ $st = $3 ] && grep -q "$4" $out || { echo "$1, TLS 1.$v, $2: it ended with $st"; cat $out; exit 1; }
	) &
	pages="$pages $!"
}

# Keys are typed at it, each once the last did something
menus() {
	mkfifo keys
	mkdir home
	HOME=$PWD/home pty links page.html <keys >shown &
	exec 3>keys
	# it greets who has a new home
	seen "Welcome to links!"
	printf "\r" >&3
	# the link is what it shows last
	seen "next.html"
	printf "\r" >&3
	seen "This is the next page."
	printf z >&3
	# the link is what it shows last
	seen "next.html"
	printf q >&3
	seen "Do you really want to exit Links?"
	printf "\r" >&3
	exec 3>&-
	wait $!
}
# waits till the terminal shows $1, then forgets all up to there. What isn't plain text, as a move of the cursor, starts a line
at=0
seen() {
	n=0
	until k=$(tr -c " -~" "\n" <shown | tail -n +$((at + 1)) | grep -nF -e "$1" | head -n 1) && [ -n "$k" ]; do
		n=$((n + 1))
		[ $n -lt 100 ] || { echo "waited for: $1"; tr -cs " -~" "\n" <shown; exit 1; }
		sleep 0.1
	done
	at=$((at + ${k%%:*}))
}

# With -g there are pictures: a JPEG that's red, & then a progressive one that's blue. Text is smooth, so it has many greys.
# Then it's asked to quit, & enter says yes
screen() {
	{ sleep 3; echo "text 113"; sleep 1; printf "key 28 1\ntext 13\nkey 28 0\n"; } | headless -g page.ppm timeout 20 links -g pictures.html
	od -An -v -t x1 page.ppm | awk '{ for (i = 1; i <= NF; i++) if (++n > 15) { p = p $i; if (n % 3 == 0) { c[p]++; if (!first && (p == "fe0000" || p == "0000fe")) first = p; p = "" } } }
		END { for (p in c) all++; print c["fe0000"] + 0, c["0000fe"] + 0, (all > 20), first }' >colors
	[ "$(cat colors)" = "256 256 1 fe0000" ] || { echo "red, blue, whether there are many colors, & which is first: $(cat colors)"; exit 1; }
}
