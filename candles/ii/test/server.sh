# The IRC server candle.sh talks to. Each line it's sent has to be the one it waits for
cr=$(printf '\r')
want() {
	IFS= read -r l || l='nothing more'
	[ "$l" = "$1$cr" ] || { echo "server: wanted $1, got $l" >&2; exit 1; }
}
say() { printf '%s\r\n' "$1"; }
want 'NICK wax'
want 'USER wax localhost localhost :Wax Wing'
say ':irc.test 001 wax :Welcome'
say 'PING :abc'
want 'PONG abc'
want 'JOIN #birds'
say ':wax!w@test JOIN #birds'
say ':robin!r@test PRIVMSG #birds :hello wax'
want 'PRIVMSG #birds :hello robin'
say ':robin!r@test PRIVMSG wax :psst'
want 'QUIT :bye now'
echo ok >served
