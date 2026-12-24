# ii, an IRC client whose channels are dirs, each with a fifo, in, to write to & a file, out, to read
#   ii -s irc.libera.chat -n NICK &                 makes irc/irc.libera.chat in the current dir
#   echo "/j #waxos" >irc/irc.libera.chat/in         joins a channel, whose dir is then irc/irc.libera.chat/#waxos
version=2.0
source='https://dl.suckless.org/tools/ii-2.0.tar.gz 4f67afcd208c07939b88aadbf21497a702ad0a07f9b5a6ce861f9f39ffe5425b'
tools=posix-c-dev
wants='cwd net'
build() {
	c17 -o "$root/bin/ii" ii-2.0/ii.c
	mkdir "$root/etc"
	cp /etc/hosts /etc/resolv.conf "$root/etc/"
	# it writes to irc in the user's home, which here is the dir it's started in, as that's all it can reach outside its box
	echo 'root:x:0:0:root:.:/bin/sh' >"$root/etc/passwd"
}
