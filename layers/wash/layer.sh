# the shell: wash, the POSIX sh. Also installed as sh
needs=base
build() { cp "$root/bin/wash" "$root/bin/sh"; }
