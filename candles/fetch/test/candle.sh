# fetch gets files from GitHub & sqlite.org, so this needs the network
tools="$tools posix" source= wants='net /etc/resolv.conf'
build() {
	bad() { echo "$*"; exit 1; }
	# more than one server, & GitHub sends us on to another
	while read -r url sum; do
		fetch "$url" "$sum" >f
		[ -s f ] || bad "$url: it wrote nothing"
	done <<-E
		https://github.com/lua/lua/archive/7579fc9d7ed90240487251dfb69168f8e64e9294.tar.gz 93f129a074841f432a77094d41abd04c0224a6b21e376714440665f5a7e3c5a8
		https://www.sqlite.org/2026/sqlite-autoconf-3510200.tar.gz fbd89f866b1403bb66a143065440089dd76100f2238314d92274a082d4f2b7bb
	E
	# without a sum it takes what it gets
	fetch https://www.sqlite.org/robots.txt | grep -qi user-agent || bad "not without a sum"
	# not with another sum, nor over http, nor when it is not there
	z=0000000000000000000000000000000000000000000000000000000000000000
	for u in https://www.sqlite.org/robots.txt http://www.sqlite.org/ https://www.sqlite.org/nosuch https://nosuch.invalid/; do
		if fetch "$u" $z >f 2>e; then bad "$u: it took that"; fi
		[ ! -s f ] || bad "$u: it wrote something"
		cat e
	done
}
