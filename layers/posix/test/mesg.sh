bad 2 '' mesg x
bad 2 '' mesg y n
bad 2 '' mesg ''
# on Linux /dev/tty isn't ours to change
if [ -d /etc/waxos ] && [ -t 0 ]; then
	ok 0 'is y\n' mesg
	ok 1 '' mesg n
	ok 1 'is n\n' mesg
	ok 0 '-\n' sh -c 'who -T | cut -d " " -f 2'
	bad 1 '' write root
	ok 0 '' mesg y
	ok 0 'is y\n' mesg
	ok 0 '+\n' sh -c 'who -T | cut -d " " -f 2'
fi
