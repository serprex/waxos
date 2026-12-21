/* Flat waxhost image at LOAD: the file is objcopy -O binary of this ELF,
   one segment, so the kernel loads it at that address & jumps to its start.
   TLS is a block of .tdata then .tbss that musl's init_tls copies & zeroes. */
/* kernel/src/image.rs has LOAD too. */
LOAD = 0x10000000;
OUTPUT_FORMAT(elf64-x86-64)
ENTRY(_start)
PHDRS {
	all PT_LOAD FLAGS(7);
}
SECTIONS {
	. = LOAD;
	.text : AT(LOAD) {
		*(.text.boot)
		*(.text .text.*) *(.rodata .rodata.*) *(.data.rel.ro*) *(.got .got.*) *(.got.plt) *(.data .data.*) *(.bss .bss.*) *(COMMON)
	} :all
	/* The PT_TLS header musl's init_tls reads through AT_PHDR (see crt.S). */
	.phdr : AT(ADDR(.phdr)) {
		__ptls = .;
		LONG(7) /* PT_TLS */
		LONG(7) /* PF_R|PF_W */
		QUAD(0) /* p_offset */
		QUAD(__tdata_start) /* p_vaddr */
		QUAD(__tdata_start) /* p_paddr */
		QUAD(__tdata_end - __tdata_start) /* p_filesz */
		QUAD(__tbss_end - __tdata_start) /* p_memsz */
		QUAD(8) /* p_align */
	} :all
	.tdata : AT(ADDR(.tdata)) {
		__tdata_start = .;
		*(.tdata .tdata.*)
		. = ALIGN(8);
		__tdata_end = .;
	} :all
	.tbss : {
		__tbss_start = .;
		*(.tbss .tbss.*)
		__tbss_end = .;
	} :all
	. = ALIGN(4096);
	/DISCARD/ : {
		*(.eh_frame*) *(.comment) *(.note*) *(.gnu*) *(.dynamic) *(.rela*) *(.init) *(.fini) *(.init_array*) *(.fini_array*) *(.interp) *(.gcc_except_table*)
	}
}
