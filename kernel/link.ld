/* QEMU's PVH boot loads the kernel at its physical addresses & starts _start32 in 32 bit mode.
   Memory is mapped 1:1, so these are also the virtual addresses */
ENTRY(_start32)
SECTIONS {
	. = 1M;
	.note.pvh : { KEEP(*(.note.pvh)) }
	.text : { *(.text.boot) *(.text .text.*) }
	.rodata : ALIGN(4K) { *(.rodata .rodata.*) }
	.data : ALIGN(4K) { *(.data .data.*) }
	.bss : ALIGN(4K) {
		__bss_start = .;
		*(.bss .bss.*) *(COMMON)
		__bss_end = .;
	}
	__kernel_end = ALIGN(4K);
	/DISCARD/ : { *(.eh_frame*) *(.comment) }
}
