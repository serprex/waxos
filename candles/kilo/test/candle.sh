# Types at kilo, & looks at what it shows & saves
tools="$tools waxwing" source=
build() {
	printf 'int a;\n\tb\nlast\n' >a.c
	start a.c
	type x
	# the size is the terminal's: the status line is 40 wide, in the row after 10 of text
	seen "a.c - 3 lines (modified)             1/3"
	type '\023'
	seen "bytes written"
	printf 'xint a;\n\tb\nlast\n' | cmp - a.c
	# backspace, down, end of line by arrows, a new line, then find
	type '\177\033[B\033[C\033[C!\rnew'
	seen "4 lines"
	type '\006las'
	seen "Search: las"
	type '\r'
	type ">"
	type '\023'
	seen "bytes written"
	printf 'int a;\n\tb!\nnew\n>last\n' | cmp - a.c
	# int is a type & has its color
	tr "\033" "\n" <shown | grep -q '^\[[0-9]*mint'
	type '\021'
	ends

	# one that isn't there. With changes ctrl+Q has to be typed 4 times
	start new.txt
	type 'hello\021'
	seen "unsaved changes"
	[ ! -e new.txt ]
	type '\023'
	seen "bytes written"
	echo hello | cmp - new.txt
	type '!\021\021\021\021'
	ends
	echo hello | cmp - new.txt
}
# start FILE: opens it, with 12 rows & 40 columns
start() {
	rm -f keys
	mkfifo keys
	at=0
	pty -s 12x40 kilo $1 <keys >shown &
	exec 3>keys
	seen HELP:
}
type() { printf "$1" >&3; }
# ends: it quits, & with 0
ends() {
	exec 3>&-
	wait $!
}
# waits till the terminal shows $1, then forgets what was shown up to now. What isn't plain text, as a move of the cursor, starts a line
seen() {
	n=0
	until tail -c +$((at + 1)) shown | tr -c " -~" "\n" | grep -qF -e "$1"; do
		n=$((n + 1))
		[ $n -lt 100 ] || { echo "waited for: $1"; tr -cs " -~" "\n" <shown; exit 1; }
		sleep 0.1
	done
	at=$(wc -c <shown)
}
