# mail goes to the file m here, & HOME is here too. m? are mailboxes these make
box() {
	printf 'From ann Mon Jan  5 10:00:00 2026\nFrom: Ann <ann@far.org>\nTo: root, bob@far.org\nCc: cid@far.org\nSubject: Plans\nStatus: O\n\nfirst text\n\n'
	printf 'From bob Tue Jan  6 11:30:00 2026\nFrom: bob@far.org\nTo: root\nSubject: lunch\n\nsoup?\n\nFrom the kitchen\n\n' | sed 's/^From the/>&/'
	printf 'From root Wed Jan  7 12:00:00 2026\nFrom: root\nTo: root\nReply-To: list@far.org\nSubject: a note\n\n1\n2\n3\n'
}
box >mbx
printf "set quiet noprompt\n" >mrc
export HOME="$PWD" MAIL="$PWD/m" LOGNAME=root MAILRC="$PWD/mrc"
unset DEAD MBOX EDITOR VISUAL PAGER LISTER SHELL
# mx COMMANDS [OPTION ..]: gives these to mailx, reading a copy of mbx as the system mailbox
mx() {
	cat mbx >m
	rm -f mbox
	c=$1
	shift
	x sh -c 'printf "$1" | { shift; mailx -nN "$@"; }' sh "$c" "$@"
}
t() { st=$1 out=$2; shift 2; mx "$@" >mout 2>mst; ok "$st" "$out" cat mout; }
# sending
rm -f m
printf 'hi\nFrom here\n~q\n' | ok 0 '' mailx -s 'a  subject' root
ok 0 'From: root\nTo: root\nSubject: a  subject\n\nhi\n>From here\n~q\n\n' sh -c 'sed "/^From /d; /^Date: /d; /^Message-ID: /d" m'
ok 0 '1\n1\n' sh -c 'grep -c "^From root ... ... [ 0-9][0-9] [0-9:]* 20" m; grep -c "^Date: ..., [0-9]* ... 20[0-9][0-9] [0-9:]* +0000$" m'
printf '' | ok 0 '' mailx -E -s none root
printf 'x\n' | bad 1 '' mailx nosuch
printf 'x\ny\n' | bad 1 '' mailx me@example.com
ok 0 'x\ny\n' cat dead.letter
bad 2 '' mailx -s x
bad 2 '' mailx -z
ok 0 '' mailx -e
rm m
ok 1 '' mailx -e
ok 0 'No mail for root\n' mailx
# reading
t 0 '>N  2 bob@far.org        Tue Jan  6 11:30    8/102   lunch\n' 'from\n'
t 0 ' U  1 ann@far.org        Mon Jan  5 10:00    8/133   Plans\n>N  2 bob@far.org        Tue Jan  6 11:30    8/102   lunch\n N  3 root               Wed Jan  7 12:00    9/101   a note\n' 'h\n'
t 0 '2\n' '=\n'
t 0 'Message 2:\nFrom bob Tue Jan  6 11:30:00 2026\nFrom: bob@far.org\nTo: root\nSubject: lunch\n\nsoup?\n\n>From the kitchen\n' 'p\nx\n'
t 0 'Message 3:\nFrom root Wed Jan  7 12:00:00 2026\nSubject: a note\n\n1\n2\n3\n' 'retain subject\n$\nx\n'
t 0 'Message 3:\nFrom root Wed Jan  7 12:00:00 2026\nTo: root\n' 'ignore from subject reply-to\nset toplines=2\ntop 3\nx\n'
# lists
sz() { t 0 "$2" "size $1\nx\n"; }
sz '1-2' '1: 133\n2: 102\n'
sz '*' '1: 133\n2: 102\n3: 101\n'
sz '^ $' '1: 133\n3: 101\n'
sz ':u' '1: 133\n'
sz ':n' '2: 102\n3: 101\n'
sz '/PLAN' '1: 133\n'
sz 'bob' '2: 102\n'
sz 'ann@far.org +' '1: 133\n3: 101\n'
sz '-' '1: 133\n'
# what's where after q
where() { ok 0 "$1" sh -c 'for f in m mbox; do [ ! -f $f ] || echo $f $(grep "^Subject" $f | cut -d " " -f 2-); done'; }
t 0 '' 'x\n'; where 'm Plans lunch a note\n'
t 0 '' 'd 1\nq\n'; where 'm lunch a note\n'
t 0 '' 'd 1\n'; where 'm lunch a note\n'
t 0 '' 'd *\nset keep\nq\n'; where 'm\n'
t 0 '' 'd *\nu 2\nset hold\nq\n'; where 'm lunch\n'
t 0 "Moved 1 message to $PWD/mbox\n" 'mbox 2\nq\n'; where 'm Plans a note\nmbox lunch\n'
t 0 '' 'touch 2\nset hold\nq\n'; where 'm Plans lunch a note\n'
t 0 "\"$PWD/m\": 3 messages 2 new 1 unread\n" 'file\nx\n'
rm -f s
t 0 '"s" 8/133\n"s" 8/102\n' 's 1 s\nc 2 s\nhold 2\nq\n'; where 'm lunch a note\n'
ok 0 'Subject: Plans\nSubject: lunch\n' grep '^Subject' s
rm -f s
t 0 '"s" 1/11\n' 'w 1 s\nx\n'; ok 0 'first text\n' cat s
t 0 '"ann" 8/133\n' 'S 1\nx\n'
mkdir -p dir
t 0 "\"$PWD/dir/b c\" 8/133\n" 'set folder=dir\ns 1 +"b c"\nx\n'
t 0 "b c\n" 'set folder=dir\nfolders\nx\n'
# writing: to root it comes to m, but reading m that isn't seen till after
new() { ok 0 "$1" sh -c 'sed -n "/^Message-ID/d; /^Date/d; $(($(grep -c "" mbx) + 1)),\$p" m | sed "/^From /d; /^Status/d; /^$/d"'; }
t 0 '' 'alias us root root@localhost\nmail us\n~s about it\none\n~~two\n~.\nx\n'; new 'From: root\nTo: root\nSubject: about it\none\n~two\n'
t 0 '' 'set metoo\nR 2\n~t root\nyes\n~q\nx\n'; new ''
t 0 'To: bob@far.org\nSubject: Re: lunch\n\n' 'r 2\n~p\n~x\nx\n'
t 0 'To: ann@far.org, bob@far.org\nSubject: Re: Plans\nCc: cid@far.org\n\n' 'r 1\n~p\n~x\nx\n'
t 0 'To: ann@far.org\nSubject: Re: Plans\n\n' 'R 1\n~p\n~x\nx\n'
t 0 'To: ann@far.org\nSubject: Re: Plans\nCc: cid@far.org\n\n' 'alternates bob@far.org\nr 1\n~p\n~x\nx\n'
t 0 'To: list@far.org\nSubject: Re: a note\n\n' 'r 3\n~p\n~x\nx\n'
t 0 'Inserted 1 message\n4 lines added\n' 'retain subject\nset indentprefix="> " sign="by\\nme"\nmail root\n~m 1\n~r !seq 4 2>/dev/null || printf "1\\n2\\n3\\n4\\n"\n~a\n~| grep -v 3\n~.\nx\n'
new 'From: root\nTo: root\n> From ann Mon Jan  5 10:00:00 2026\n> Subject: Plans\n> first text\n1\n2\n4\nby\nme\n'
# files & conditions
printf 'if s\necho sending\nelse\necho reading\nendif\nset x="a b"\n' >rc
t 0 'reading\n' 'source rc\nx\n'
t 0 'a "b" c\n' "echo a '\"b\"' c\n# nothing\nx\n"
t 0 'one two\n' 'ec\\\nho one two\nx\n'
t 0 'soup?\n' 'pipe 2 "grep soup"\nx\n'
t 0 'out\n!\nout\n!\n' 'set bang\n!echo out\n!!\nx\n'
t 0 '' 'nosuch\nd 9\nx\n'; ok 0 'nosuch: not a command. ? lists them\n9: no such message\n' cat mst
printf 'if s\necho sending\nendif\n' >rc
echo hi | ok 0 'sending\n' env MAILRC=rc mailx root
ok 0 '>U  1 ann@far.org        Mon Jan  5 10:00    8/133   Plans\n' sh -c 'sed 9q mbx >s; mailx -H -f s'
# its files are in a new dir in TMPDIR, whatever is there already, & are gone after
mkdir "m't d" "m't d/mailx.0"
echo old >"m't d/mailx.0/mail"
printf '#!/bin/sh\nsed s/one/two/ "$1" >ed.new; cat ed.new >"$1"\n' >med
chmod +x med
kept=$TMPDIR
export TMPDIR="$PWD/m't d"
t 0 '' 'set EDITOR=./med\nmail root\none\n~e\n~| cat - mrc\n~.\nd 1\nq\n'; where 'm lunch a note\n'
ok 0 'two\nset quiet noprompt\n' sh -c 'tail -n 3 m | sed "/^$/d"'
ok 0 'mailx.0\nold\n' sh -c "ls \"m't d\"; cat \"m't d/mailx.0/mail\""
export TMPDIR="$PWD/nosuchdir"
t 0 '' 'mail root\n~e\n~x\nx\n'; ok 0 "can't write a temporary file\n" sh -c 'tail -n 1 mst'
export TMPDIR=$kept
