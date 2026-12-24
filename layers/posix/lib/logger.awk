# logger: see user/logger, which runs this
@include "opt.awk"
@include "date.awk"
BEGIN {
	TOOL = "logger"; optind = 1
	tag = "root"; pri = "user.notice"
	while ((c = opt("f:ip:t:")) != "") {
		if (c == "f") file = optarg
		else if (c == "i") id = "[" pid "]"
		else if (c == "p") pri = optarg
		else tag = optarg
	}
	if (pri !~ /^(user|local[0-7])\.(emerg|alert|crit|err|warning|notice|info|debug)$/) usage("bad priority: " pri)
	system("mkdir -p '" top "/var/log'")
	out = top "/var/log/messages"
	if (optind < ARGC) {
		for (l = ARGV[optind++]; optind < ARGC; optind++) l = l " " ARGV[optind]
		put(l)
	} else {
		file = file == "" || file == "-" ? "/dev/stdin" : file
		while ((r = (getline l < file)) > 0) if (l != "") put(l)
		if (r < 0) warn(file ": can't read it")
	}
	if (close(out) > 0) warn(out ": can't write it")
	exit st
}
function put(m,   t) {
	t = now()
	civil(int(t / 86400))
	# one line for each message
	gsub(/\n/, "\\n", m)
	printf "%04d-%02d-%02dT%02d:%02d:%02dZ %s %s%s: %s\n", Y, M, D, int(t / 3600) % 24, int(t / 60) % 60, t % 60, pri, tag, id, m >>out
	fflush(out)
}
