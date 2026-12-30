# How waxos is started on this computer. run.sh uses this, & seed.sh puts it in the run.sh it makes, so it needs no other file

# word TEXT: as a word of the kernel's commands
word() { printf '%s' "$1" | sed 's/[^A-Za-z0-9_./-]/\\&/g'; }
# quoted ARG ..: as one command
quoted() {
	for a in "$@"; do printf '%s\n' "$a" | sed "s/'/'\\\\''/g; 1s/^/'/; \$s/\$/' /" | awk 'NR > 1 { print "" } { printf "%s", $0 }'; done
}
# those we can read. Linux says what buttons each device has as 64-bit words, the last first, & a gamepad has number 0x130
gamepads() {
	for f in /sys/class/input/event*; do
		if [ -r "/dev/input/${f##*/}" ] && awk '{ exit !(NF > 4 && $(NF - 4) ~ /[13579bdf]............$/) }' "$f/device/capabilities/key" 2>/dev/null; then echo "/dev/input/${f##*/}"; fi
	done | head -n 4
}
# the UEFI firmware for QEMU. Each distro has it elsewhere
ovmf() {
	for f in "$OVMF" /usr/share/edk2/x64/OVMF.4m.fd /usr/share/ovmf/OVMF.fd /usr/share/qemu/OVMF.fd /usr/share/edk2/ovmf/OVMF.fd /usr/share/qemu/ovmf-x86_64.bin; do
		if [ -f "$f" ]; then echo "$f"; return; fi
	done
	echo "OVMF, UEFI firmware for QEMU, isn't where it's looked for. OVMF=FILE says where it is" >&2
	return 1
}
# qemu CPU SEED TAPE: gives the status waxos ended with. display=1 has a window & sound, & volume=FILE a disk for files that last.
# With uefi=DIR it starts from that dir, see uefi_dir in tape.sh, & SEED & TAPE aren't used
qemu() {
	cpu=$1 seed=$2 tape=$3 st=0
	screen="-display none -vga none"
	if [ -n "$display" ]; then
		case $cpu in x86) qemu=x86_64 bus=pci ;; arm64) qemu=aarch64 bus=device ;; riscv) qemu=riscv64 bus=device ;; esac
		# GTK's window can't hold the mouse on Wayland: it stops at the edges
		window=gtk,zoom-to-fit=on
		! qemu-system-$qemu -display help | grep -qx sdl || window=sdl
		screen="-display $window -device virtio-gpu-$bus -device virtio-keyboard-$bus -device virtio-tablet-$bus -device virtio-mouse-$bus"
		[ $cpu != x86 ] || screen="-vga none $screen"
		for p in ${PADS-$(gamepads)}; do screen="$screen -device virtio-input-host-$bus,evdev=$p"; done
		# with none of these there's no sound
		[ -n "$AUDIO" ] || AUDIO=$(qemu-system-$qemu -audiodev help | grep -x -m 1 -e pipewire -e pa -e alsa) || :
		[ -z "$AUDIO" ] || screen="$screen -audiodev $AUDIO,id=snd -device virtio-sound-$bus,audiodev=snd,streams=1"
	fi
	disk=
	if [ -n "$volume" ]; then
		disk=virtio-blk-device
		[ $cpu != x86 ] || disk=virtio-blk-pci,disable-legacy=on
		disk="-device $disk,drive=volume"
	fi
	# QEMUFLAGS come last, so they can change the others
	if [ -n "$uefi" ]; then
		firm=$(ovmf) || return
		# what the firmware writes there is dropped
		set -- -bios "$firm" -drive "if=none,id=boot,format=raw,snapshot=on,file=fat:$uefi" -device ide-hd,drive=boot,bootindex=0
	else set -- -kernel "$seed" -initrd "$tape"; fi
	set -- -m 2G -no-reboot $screen -serial mon:stdio -netdev "user,id=net$HOSTFWD" "$@" $disk \
		${volume:+-drive "if=none,id=volume,format=raw,file=$(printf %s "$volume" | sed 's/,/,,/g')"} $QEMUFLAGS
	# the virt machines have the card without PCI, & by default as it was before virtio 1.0
	mmio="-global virtio-mmio.force-legacy=false -device virtio-net-device,netdev=net"
	case $cpu in
	x86)
		accel="-accel kvm -cpu host"
		[ -w /dev/kvm ] || accel="-cpu max"
		# with -nic the card has no interrupts
		qemu-system-x86_64 $accel -device virtio-net-pci,netdev=net,romfile= -smp "${CPUS:-$(nproc)}" -device isa-debug-exit,iobase=0xf4,iosize=1 "$@" || st=$?
		# isa-debug-exit makes QEMU exit with (status << 1) | 1
		[ $((st & 1)) = 1 ] && st=$((st >> 1)) ;;
	arm64)
		n=${CPUS:-$(nproc)}
		[ "$n" -le 8 ] || n=8
		qemu-system-aarch64 -M virt -cpu cortex-a72 -smp "$n" -semihosting $mmio "$@" || st=$? ;;
	riscv) qemu-system-riscv64 -M virt -bios none -smp "${CPUS:-$(nproc)}" $mmio "$@" || st=$? ;;
	esac
	return $st
}
