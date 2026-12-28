ok 0 'ed [-p string] [-s] [file]: edits a text file by commands, a line editor\n' sh -c 'man ed | sed 1q'
ok 0 'cd [-L|-P] [dir]: goes to dir' sh -c 'man cd | sed "1q" | cut -c 1-29 | tr -d "\n"'
# other names for a tool, & those that are part of sh
ok 0 '1\n1\n1\n' sh -c 'man vi | grep -c "^ex & vi:"; man [ | grep -c "^test expression"; man awk | grep -c "^wawk "'
ok 0 'export: part of sh. See man sh\n' man export
ok 1 'xgettext: a standard tool that waxos does not have here\n' man xgettext
ok 0 'mailx [-E] [-s subject] address ..: sends the text on stdin as mail\n' sh -c 'man mailx | sed 1q'
bad 1 '' man nosuchtool
bad 2 '' man
bad 2 '' man -z
ok 0 'bc [-l] [file..]: a calculator\n' man -k CALCULATOR
bad 1 '' man -k nosuchword
# each command in /bin has something, but for those of candles
ok 0 '' sh -c 'for f in "${WAXBIN:-/bin}"/*; do case ${f##*/} in wash|wawk) continue ;; esac; cut -d " " -f 4 /candles/*/info 2>/dev/null | grep -Fqx "bin/${f##*/}" && continue; man "${f##*/}" >man.txt || echo "${f##*/}"; [ -s man.txt ] || echo "$f"; done'
bad 1 '' talk someone
bad 2 '' talk
