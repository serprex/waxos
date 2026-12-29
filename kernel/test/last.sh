#!/bin/sh
# Tests that files last in dirs that seed.sh makes, also when waxos is killed. layers/os/test/test.sh tests the volume by itself
#   ./kernel/test/last.sh [x86 linux arm64 riscv wasm ..]     from the top dir. x86 & linux if none is given
set -e
export LC_ALL=C
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
bad() { echo "$*"; exit 1; }
one() {
	cpu=$1 d="$t/$1, dir"
	run() { timeout 60 "$d/run.sh" "$@" </dev/null 2>&1 | tr -d '\r'; }
	run sh -c 'mkdir -p /home/a; cd /home/a; echo one >f; ln f g; ln -s f s; mkfifo p; chmod 600 f; mv /bin/true /bin/true2; pwd' >"$t/$cpu.1"
	[ "$(cat "$t/$cpu.1")" = /home/a ] || bad "$cpu: the first time it said $(cat "$t/$cpu.1")"
	st=0
	timeout 60 "$d/run.sh" sh -c 'cd /home/a; echo two >>g; exit 5' </dev/null >/dev/null 2>&1 || st=$?
	[ $st = 5 ] || bad "$cpu: it ended with $st, not 5"
	have=$(run sh -c 'cd /home/a; cat s; ls -l | sed 1d | cut -c 1-12; ls /bin/true*; ls /dev/null')
	want=$(printf '%s\n' one two '-rw------- 2' '-rw------- 2' 'prw-r--r-- 1' 'lrwxrwxrwx 1' /bin/true2 /dev/null)
	[ "$have" = "$want" ] || bad "$cpu: the third time it said $have"
	# /tmp doesn't last, & is a file system of its own
	have=$(run sh -c 'cd /tmp; echo a >f; mkdir d; ln f /home/a/t 2>/dev/null || echo no; rmdir /tmp 2>/dev/null || echo no; pwd; mv f /home/a/t; cat /home/a/t; echo b >f')
	[ "$have" = "$(printf '%s\n' no no /tmp a)" ] || bad "$cpu: with /tmp it said $have"
	have=$(run sh -c 'ls -A /tmp; cat /home/a/t; ls -d /tmp')
	[ "$have" = "$(printf '%s\n' a /tmp)" ] || bad "$cpu: the next time /tmp had $have"
	# jobs of at from before are run, though its lock is there still, with a pid that's another program's now
	run sh -c 'mkdir -p /var/spool/at; cd /var/spool/at; echo "echo ran >/home/a/ran" >a.1.1; ln -s 1 lock'
	have=$(run sh /lib/boot.sh sh -c 'n=0; until [ -f /home/a/ran ] || [ $n = 20 ]; do sleep 1; n=$((n + 1)); done; cat /home/a/ran')
	[ "$have" = ran ] || bad "$cpu: a job from before gave $have"
	# commands start in /, & what's in init in /root. A dir from before there was one has / as HOME
	have=$(run sh -c 'echo ~; pwd; ls -A /root; echo "sh -c pwd" >/etc/waxos/init')
	[ "$have" = "$(printf '%s\n' /root /)" ] || bad "$cpu: HOME & where it starts are $have"
	have=$(run)
	[ "$have" = /root ] || bad "$cpu: with no command it starts in $have"
	have=$(run sh -c 'echo ~; pwd; rmdir /root')$(run sh -c 'echo ~; pwd')$(run)
	[ "$have" = "$(printf '%s\n' /root // //)" ] || bad "$cpu: with no /root it said $have"
	case $cpu in x86 | arm64 | riscv)
		# a file that's more than what's kept in memory, 64 MB, with changes here & there
		big='for k in 0 9 50 89; do echo "mark $k" | dd of=big bs=1048576 seek=$k conv=notrunc 2>/dev/null; done; cksum big'
		have=$(run sh -c "cd /home/a; dd if=/dev/zero of=big bs=1048576 count=90 2>/dev/null; $big")
		(mkdir "$t/$cpu.d" && cd "$t/$cpu.d" && dd if=/dev/zero of=big bs=1048576 count=90 2>/dev/null && eval "$big" && rm big) >"$t/$cpu.big"
		[ "$have" = "$(cat "$t/$cpu.big")" ] || bad "$cpu: a big file had $have"
		have=$(run sh -c 'cd /home/a; cksum big; rm big')
		[ "$have" = "$(cat "$t/$cpu.big")" ] || bad "$cpu: the next time a big file had $have"
		# a change is written after 5 s, also when nothing asks
		QEMUFLAGS="-pidfile $t/$cpu.pid" "$d/run.sh" sh -c 'echo three >/home/a/late; echo ready; sleep 60' </dev/null >"$t/$cpu.2" 2>&1 &
		n=0
		until grep -q ready "$t/$cpu.2" || [ $n = 300 ]; do sleep 0.1; n=$((n + 1)); done
		sleep 7
		kill -9 "$(cat "$t/$cpu.pid")"
		wait $! || :
		[ "$(run cat /home/a/late)" = three ] || bad "$cpu: a change was lost when it was killed"
		# a disk that isn't a volume isn't written to
		dd if=/dev/zero of="$d/volume" bs=1024 count=1024 2>/dev/null
		echo mine | dd of="$d/volume" conv=notrunc 2>/dev/null
		cp "$d/volume" "$t/$cpu.v"
		case $(run echo ran) in *"can't read its files"*) ;; *) bad "$cpu: it took a disk that isn't a volume" ;; esac
		cmp "$d/volume" "$t/$cpu.v" || bad "$cpu: it wrote to a disk that isn't a volume" ;;
	esac
	echo "ok files last on $cpu"
}
# they build in the same place, so one after another
for cpu in ${*:-x86 linux}; do CPU=$cpu ./seed.sh -l posix "$t/$cpu, dir" >/dev/null; done
all=
for cpu in ${*:-x86 linux}; do
	one $cpu &
	all="$all $!"
done
st=0
for p in $all; do wait $p || st=1; done
exit $st
