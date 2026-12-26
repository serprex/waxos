# ii talks to server.sh. posix-c-dev is first, so that /etc/passwd is ii's
tools="posix-c-dev $tools" source= wants=net
build() {
	# until_ CMD ..: waits for it to be true, for 20 s at most
	until_() {
		n=0
		until "$@" 2>/dev/null; do
			n=$((n + 1))
			[ $n -lt 200 ] || { echo "waited for: $*"; cat log; exit 1; }
			sleep 0.1
		done
	}
	c17 -o serve serve.c
	./serve port sh server.sh 2>log &
	until_ test -s port
	ii -s localhost -p "$(cat port)" -n wax -f "Wax Wing" >ii.log 2>&1 &
	d=irc/localhost
	until_ grep -q Welcome $d/out
	echo "/j #birds" >$d/in
	until_ grep -q "<robin> hello wax" "$d/#birds/out"
	echo "hello robin" >"$d/#birds/in"
	until_ grep -q "<robin> psst" $d/robin/out
	grep -q "<wax> hello robin" "$d/#birds/out"
	echo "/q bye now" >$d/in
	wait $!
	until_ test -s served
	# it takes its fifos with it
	[ ! -e $d/in ]
	[ ! -e "$d/#birds/in" ]
}
