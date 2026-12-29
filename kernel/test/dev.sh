#!/bin/sh
# Tests the screen & sound with dev.c: on Linux, wasm & waxos in waxos, where they go to files, & in QEMU, which has devices for them
#   ./kernel/test/dev.sh [linux wasm waxos x86 arm64 riscv]     from the top dir, after ./run.sh -n, with a CPU each.
# In QEMU there's a gamepad too, if /dev/uinput can be written to, which makes one
set -e
t=$(mktemp -d)
vm= cat= made=
trap 'kill $vm $cat $made 2>/dev/null || :; rm -rf "$t"' EXIT
mkdir "$t/w"
cp kernel/test/dev.c "$t/w/"
# the samples of a wav, one a line: left & right
samples() { tail -c +45 "$1" | od -An -v -t d2 -w4; }
bad() { echo "$a: $*"; exit 1; }
# the picture, worked out again
awk 'function at(x, y) { return x * 4 " " y * 5 " " xor_(x, y) }
	function xor_(a, b, r, k) { for (k = 1; k < 64; k *= 2) if (int(a / k) % 2 != int(b / k) % 2) r += k; return r + 0 }
	BEGIN { for (y = 0; y < 48; y++) for (x = 0; x < 64; x++) print(x >= 40 && x < 56 && y >= 30 && y < 38 ? at(x - 32, y - 26) : at(x, y)) }' >"$t/want"

# In QEMU, with no window. boot NAME SCRIPT: runs that with dev there. Its sound goes to NAME.wav, & $t/mon.in takes QEMU's commands, as JSON
boot() {
	AUDIO="wav,path=$t/$1.wav,out.mixing-engine=off" QEMUFLAGS="$QEMUFLAGS -display none -monitor none -qmp pipe:$t/mon" PADS=$pad CPU=$a timeout 100 \
		./run.sh -d -q -- sh -ec "cd /tmp; printf %s \"\$1\" >dev.c; c17 -o dev dev.c; $2" sh "$(cat kernel/test/dev.c)" </dev/null >"$t/$1.out" 2>&1
}
# waits till $1 is in what events said
heard() {
	n=0
	until grep -qs "^$1" "$t/events.out"; do
		n=$((n + 1))
		[ $n -lt 200 ] && kill -0 $vm 2>/dev/null || { cat "$t/events.out"; bad "it didn't say $1"; }
		sleep 0.1
	done
}
qmp() { echo "{\"execute\":\"$1\"${2:+,\"arguments\":$2}}" >&3; }
say() { qmp human-monitor-command "{\"command-line\":\"$1\"}"; }
# place X Y, of 32768
place() { qmp input-send-event "{\"events\":[$(axis x $1),$(axis y $2)]}"; }
axis() { echo "{\"type\":\"abs\",\"data\":{\"axis\":\"$1\",\"value\":$2}}"; }
pads() {
	heard 'event 10 0 1'
	# type, code & value from Linux, then what comes of it
	while read -r type code value kind what is; do
		echo "$type $code $value" >&4
		heard "event $kind $what $is[^0-9]"
	done <<-E
		1 304 1  11 304 1
		1 304 0  11 304 0
		1 307 1  11 308 1
		1 307 0  11 308 0
		1 308 1  11 307 1
		1 308 0  11 307 0
		3 16 -1  11 546 1
		3 16 1   11 547 1
		3 16 0   11 547 0
		3 17 -1  11 544 1
		3 17 1   11 545 1
		3 17 0   11 545 0
		3 0 32767   12 0 32767
		3 1 -32768  12 1 -32767
		3 4 -16384  12 4 -16384
		3 5 255  12 5 32767
		3 5 0    11 313 0
		3 2 51   12 2 6553
	E
	grep -q '^event 11 313 1[^0-9]' "$t/events.out" && grep -q '^event 11 546 0[^0-9]' "$t/events.out" || bad "the gamepad's trigger or cross"
	! grep -q '^event 11 312 1[^0-9]' "$t/events.out" || bad "a trigger that's hardly down is a button"
}
qemu() {
	rm -f "$t"/mon.* "$t/pad.in"
	pad= made_one=
	if [ -w /dev/uinput ]; then
		cc -o "$t/pad" kernel/test/pad.c
		mkfifo "$t/pad.in"
		"$t/pad" <"$t/pad.in" >"$t/pad.out" & made=$!
		exec 4>"$t/pad.in"
		made_one=1
		n=0
		until [ -s "$t/pad.out" ] && pad=$(cat "$t/pad.out") && [ -r "$pad" ]; do
			n=$((n + 1))
			[ $n -lt 50 ] || bad "no gamepad was made"
			sleep 0.1
		done
	fi
	mkfifo "$t/mon.in" "$t/mon.out"
	cat "$t/mon.out" >"$t/mon.said" & cat=$!
	exec 3<>"$t/mon.in"
	boot events 'set -m; ./dev events & sleep 1; kill -STOP %1; echo stopped; sleep 1; kill -CONT %1; wait %1' & vm=$!
	qmp qmp_capabilities
	heard stopped
	sleep 0.3
	say "screendump $t/no.ppm"
	# it's told to draw again, & what it drew is still there
	heard 'event 8 0 0'
	say "screendump $t/p.ppm"
	say 'sendkey shift-b'
	heard 'event 1 42 0'
	place 16384 8192
	heard 'event 3 32 12'
	say 'mouse_button 1'
	heard 'event 5 272 1'
	say 'mouse_button 0'
	heard 'event 5 272 0'
	say 'sendkey h'
	heard 'event 9 2 0'
	say 'mouse_move 7 -3'
	heard 'event 4 7 -3'
	say 'mouse_button 4'
	heard 'event 5 274 1'
	say 'mouse_button 0'
	say 'mouse_move 0 0 1'
	say 'sendkey a'
	heard 'event 9 1 0'
	place 0 32767
	heard 'event 3 0 47'
	say 'sendkey s'
	heard 'event 9 0 0'
	[ -z "$pad" ] || pads
	say 'sendkey q'
	wait $vm || { cat "$t/events.out"; bad "events"; }
	exec 3>&-
	wait $cat || :
	[ -z "$pad" ] || { exec 4>&-; wait $made; }
	vm= cat= made= pad=
	grep -q '^event 2 0 66' "$t/events.out" || bad "no B"
	grep -q '^info 64 48 [37]' "$t/events.out" || bad "info"
	! cmp -s "$t/no.ppm" "$t/p.ppm" || bad "it's still seen when it's stopped"
	# as large as fits, 8 times at most
	[ "$(head -c 15 "$t/p.ppm" | tr '\n' ' ')" = "P6 512 384 255 " ] || bad "the picture has another size"
	tail -c +16 "$t/p.ppm" | od -An -v -t u1 -w3 | awk 'int((NR - 1) / 512) % 8 == 5 && (NR - 1) % 8 == 5 { print $1, $2, $3 }' | cmp - "$t/want" || bad "another picture"
	# each time all are closed the file starts again, so after the first a silent one stays open
	rm "$t/mon.in" "$t/mon.out"
	mkfifo "$t/mon.in" "$t/mon.out"
	cat "$t/mon.out" >/dev/null & cat=$!
	exec 3<>"$t/mon.in"
	boot tone 'set -m; ./dev 48000 2 1000 5000 100; ./dev 48000 1 100 0 20000 & ./dev 48000 2 1000 9000 200; ./dev 48000 2 1000 8000 200
		./dev 11025 1 100 7000 300 & ./dev 44100 2 50 7000 600; wait %2; ./dev 48000 1 1000 3000 400 & sleep 0.1; kill -STOP %2; sleep 0.3; kill -CONT %2; wait %2; kill %1' ||
		{ cat "$t/tone.out"; bad "tones"; }
	exec 3>&-
	wait $cat || :
	cat=
	samples "$t/tone.wav" | awk '$1 != $2 { bad = 1 } { v = $1 < 0 ? -$1 : $1; n[v]++ } v == 3000 { if (!from) from = NR; end = NR }
		END { print n[9000], n[8000], n[14000], n[3000], end - from, bad + 0 }' >"$t/n"
	awk '{ exit !($1 == 9600 && $2 == 9600 && $3 > 5000 && $4 >= 19190 && $4 <= 19210 && $5 > 30000 && !$6) }' "$t/n" || bad "the tones aren't what was played: $(cat "$t/n")"
	echo "ok $a screen, keys, mouse${made_one:+, gamepad} & sound"
}
# Waxos in waxos has a screen with keys & a mouse too when the one outside has: here headless makes that
inside() {
	. boot/tape.sh
	mkdir "$t/tape"
	{
		quoted sh -ec 'cd /tmp; printf %s "$1" >dev.c; c17 -o dev dev.c; set -m; ./dev events & sleep 1; kill -STOP %1; sleep 0.5; kill -CONT %1; wait %1' sh "$(cat kernel/test/dev.c)"
		printf '\0'
		cat out/waxos/waxwing+fetch+btget/files.tar
	} >"$t/tape/tape"
	{ sleep 3; printf '%s\n' 'key 42 1' 'key 42 0' 'text 66' 'move 32 12' 'button 272 1' 'button 272 0' 'wheel 0 120' 'key 35 1' 'key 35 0'; sleep 0.5; printf '%s\n' 'key 16 1' 'key 16 0'; } |
		CPU=linux timeout 60 ./run.sh -q -r "$PWD/out/waxos/in:/in" -r "$t/tape:/tape" -- headless -g /tape/p.ppm /in/seed /in/k1.wasm /in/wa.wasm /tape/tape >"$t/inside.out" 2>&1 ||
		{ cat "$t/inside.out"; bad "events inside"; }
	for e in 'info 64 48 3' 'event 8 0 0' 'event 1 42 1' 'event 1 42 0' 'event 2 0 66' 'event 3 32 12' 'event 5 272 1' 'event 5 272 0' 'event 6 0 120' 'event 9 2 0' 'event 1 16 0'; do
		tr -d '\r' <"$t/inside.out" | grep -qx "$e" || { cat "$t/inside.out"; bad "it didn't say $e inside"; }
	done
	[ "$(head -c 13 "$t/tape/p.ppm" | tr '\n' ' ')" = "P6 64 48 255 " ] || bad "no picture inside"
	echo "ok waxos screen, keys & mouse"
}
for a in ${*:-linux wasm waxos x86 arm64 riscv}; do
	case $a in x86 | arm64 | riscv) qemu; continue ;; esac
	run() { CPU=$a ./run.sh -q -g "$t/p.ppm" -a "$t/s.wav" -r "$t/w" -- sh -ec "$1" </dev/null; }
	run 'c17 -o dev dev.c && ./dev' || bad "no picture"
	[ "$(head -c 13 "$t/p.ppm" | tr '\n' ' ')" = "P6 64 48 255 " ] || bad "the ppm starts wrong"
	tail -c +14 "$t/p.ppm" | od -An -v -t u1 -w3 | awk '{ print $1, $2, $3 }' | cmp - "$t/want" || bad "another picture"
	# at 48000 every sample is as it was, but for silence before & after
	run './dev 48000 2 1000 9000 200' || bad "no tone"
	samples "$t/s.wav" | awk '$1 != $2 || $1 && $1 != 9000 && $1 != -9000 { bad = 1 } $1 { n++; if (n % 48 == 1 && $1 < 0) bad = 1 }
		END { exit bad || n != 9600 }' || bad "the tone isn't what was played"
	# another rate & one channel, & two at once that are too loud. The first ends sooner
	run './dev 11025 1 100 20000 300 & ./dev 44100 2 50 20000 600; wait' || bad "not two at once"
	samples "$t/s.wav" | awk '$1 > most { most = $1 } $1 < least { least = $1 } $1 { n++ }
		END { exit !(most == 32767 && least == -32768 && n > 20000 && n < 30000) }' || bad "two at once don't add up"
	# one that's stopped is silent, & then goes on with what it had
	run 'set -m; ./dev 48000 1 1000 3000 400 & sleep 0.1; kill -STOP %1; sleep 0.3; kill -CONT %1; wait %1' || bad "it didn't go on"
	samples "$t/s.wav" | awk '$1 { n++; end = NR; if (!from) from = NR } END { exit !(n >= 19190 && n <= 19210 && end - from > 30000) }' || bad "it lost some when it was stopped"
	# without files there's neither
	! CPU=$a ./run.sh -q -r "$t/w" -- ./dev 2>"$t/e" </dev/null || bad "a screen from nowhere"
	echo "ok $a screen & sound"
	[ $a != waxos ] || inside
done
