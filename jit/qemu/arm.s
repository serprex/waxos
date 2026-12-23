// What QEMU runs, for interp/examples/jit.rs: it does what's asked in the page at BOX. asm.sh makes arm.bin of it
// The host shares all memory, at the same addresses
.equ BOX, 0x40300000
.equ TABLE, 0x40301000	// from virtual to physical, made by the host: all is where it was
.equ VECTORS, 0x40302000	// made by the host too: each is a jump to fault

start:
	mov x0, #0x300000	// floats
	msr cpacr_el1, x0
	ldr x0, =VECTORS
	msr vbar_el1, x0
	// memory has to be cached for loads & stores that aren't aligned
	mov x0, #0xff
	msr mair_el1, x0
	ldr x0, =0x200803519	// 39 bits of address, 4 KiB pages, cached, 40 bits of physical address
	msr tcr_el1, x0
	ldr x0, =TABLE
	msr ttbr0_el1, x0
	tlbi vmalle1
	dsb sy
	isb
	mrs x0, sctlr_el1
	mov x1, #0x1005	// mmu, data & instruction cache
	orr x0, x0, x1
	bic x0, x0, #2	// no alignment check
	msr sctlr_el1, x0
	isb
	ldr x19, =BOX
	add sp, x19, #0x1000
	b done
// BOX has: what to do, then its args, & what came of it at 32
next:
	yield
	ldar x0, [x19]
	cbz x0, next
	ldp x1, x2, [x19, #8]
	ldr x3, [x19, #24]
	cmp x0, #1
	b.ne copy
	// 1: calls x1 with x2
	mov x0, x2
	blr x1
	str x0, [x19, #32]
	b done
// 2: puts x3 bytes of code from x2 at x1, as a runtime has to. Both ends are multiples of 16
copy:
	add x4, x1, x3
	mov x5, x1
1:	cmp x1, x4
	b.hs 2f
	ldp x6, x7, [x2], #16
	stp x6, x7, [x1], #16
	b 1b
2:	bic x6, x5, #15
3:	dc cvau, x6
	add x6, x6, #16
	cmp x6, x4
	b.lo 3b
	dsb ish
	bic x6, x5, #15
4:	ic ivau, x6
	add x6, x6, #16
	cmp x6, x4
	b.lo 4b
	dsb ish
	isb
done:
	stlr xzr, [x19]
	b next
fault:
	ldr x19, =BOX
	mrs x0, esr_el1
	mrs x1, elr_el1
	stp x0, x1, [x19, #40]
	mrs x0, far_el1
	str x0, [x19, #56]
	mov x0, #3
	stlr x0, [x19]
	b .
	.ltorg
// the host needs to know where fault is
	.balign 8
	.quad fault - start
