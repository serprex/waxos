# opt(spec): the next option letter, "" when there are none left. A letter followed by : in spec
# takes a value, put in optarg. With :: it may be left out, & is only ever in the same word. Starts at optind, which must be set to 1
function opt(spec,   a, c, i) {
	if (!optpos) {
		if (optind >= ARGC) return ""
		a = ARGV[optind]
		if (a == "--") { optind++; return "" }
		if (a !~ /^-./) return ""
		optpos = 2
	}
	a = ARGV[optind]; c = substr(a, optpos++, 1)
	i = index(spec, c)
	if (!i || c == ":") usage("unknown option -" c)
	if (substr(spec, i + 1, 2) == "::") { optarg = substr(a, optpos); optind++; optpos = 0 }
	else if (substr(spec, i + 1, 1) == ":") {
		if (optpos <= length(a)) optarg = substr(a, optpos)
		else if (++optind < ARGC) optarg = ARGV[optind]
		else usage("a value is wanted after -" c)
		optind++; optpos = 0
	} else if (optpos > length(a)) { optind++; optpos = 0 }
	return c
}
function usage(m) { print TOOL ": " m > "/dev/stderr"; exit 2 }
function warn(m) { print TOOL ": " m > "/dev/stderr"; st = 1 }
# the file for operand f: - is stdin
function fname(f) { return f == "-" ? "/dev/stdin" : f }
