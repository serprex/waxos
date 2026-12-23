// What QEMU runs, for interp/examples/jit.rs: it does what's asked in the page at BOX. asm.sh makes riscv.bin of it
// The host shares all memory, at the same addresses
.equ BOX, 0x80300000

start:
	li t0, 0x2000	// floats
	csrs mstatus, t0
	jal t0, 1f	// t0 = where a fault goes
	li s1, BOX
	csrr t0, mcause
	sd t0, 40(s1)
	csrr t0, mepc
	sd t0, 48(s1)
	csrr t0, mtval
	sd t0, 56(s1)
	li t0, 3
	fence rw, w
	sd t0, 0(s1)
	j .
1:
	csrw mtvec, t0
	li s1, BOX
	li t0, 0x1000
	add sp, s1, t0
	j done
// BOX has: what to do, then its args, & what came of it at 32
next:
	ld t0, 0(s1)
	beqz t0, next
	fence r, rw
	ld t1, 8(s1)
	ld a0, 16(s1)
	ld a2, 24(s1)
	li t2, 1
	bne t0, t2, copy
	// 1: calls t1 with a0
	jalr t1
	sd a0, 32(s1)
	j done
// 2: puts a2 bytes of code from a0 at t1, as a runtime has to
copy:
	add a2, a2, t1
1:	bgeu t1, a2, 2f
	ld t0, 0(a0)
	sd t0, 0(t1)
	addi a0, a0, 8
	addi t1, t1, 8
	j 1b
2:	fence.i
done:
	fence rw, w
	sd zero, 0(s1)
	j next
