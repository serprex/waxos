#!/bin/sh
# Starts the waxos in this dir. What it does to its files lasts: they're in root, or in volume with QEMU
#   ./run.sh                    what its layer starts, as sh
#   ./run.sh ls -l /            runs one command, & exits with its status, or 127 if that's more
#   ./run.sh -d                 with a window for programs' screen, keys & mouse, & with sound. Only in QEMU
#   CPUS=1 ./run.sh             how many cores, all of this computer's if not set. riscv & wasm have 1
#   HOSTFWD=,hostfwd=tcp::8080-:80 ./run.sh    in QEMU, what listens on port 80 there can be reached at 8080 here
#   QEMUFLAGS=.. ./run.sh       more flags for QEMU
# ^C goes to waxos. In QEMU ^A x stops it, as if the power went: the last 5 seconds of changes can be lost, but nothing that a program
# had written with fsync
set -e
cpu=
. boot/host.sh
usage() { sed -n '/^#   /s/^# *//p' "$0" >&2; exit 2; }
display= volume=
while getopts d o; do
	case $o in
	d)
		case $cpu in linux | wasm) echo "run.sh: -d is only for QEMU" >&2; exit 2 ;; esac
		display=1 ;;
	*) usage ;;
	esac
done
shift $((OPTIND - 1))
dir=$(cd "$(dirname "$0")" && pwd -P)
tape=$(mktemp)
trap 'rm -f "$tape"' EXIT
{
	cat "$dir/boot"
	case $cpu in linux | wasm) echo "real $(word "$dir/root") /" ;; esac
	if [ $# -gt 0 ]; then
		echo terminal
		quoted "$@"
	fi
	printf '\0'
	cat "$dir/files.tar"
} >"$tape"
st=0
case $cpu in
linux) "$dir/seed" "$tape" || st=$? ;;
wasm) "$dir/node/boot/seed/js/node.js" "$tape" || st=$? ;;
*)
	volume=$dir/volume
	# it only takes as much room here as what's written to it
	[ -e "$volume" ] || dd if=/dev/null of="$volume" bs=1 seek=8589934592 2>/dev/null
	qemu $cpu "$dir/seed" "$tape" || st=$? ;;
esac
exit $st
