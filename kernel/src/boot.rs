// Boot: QEMU's PVH entry starts _start32 in 32 bit protected mode, paging off,
// with ebx pointing to the hvm_start_info. This maps the first 4 GiB 1:1 with 2 MiB pages,
// turns on long mode & SSE, & calls kmain(start_info)
use core::arch::global_asm;

// The PVH note tells QEMU where the 32 bit entry is (XEN_ELFNOTE_PHYS32_ENTRY = 18)
global_asm!(
	r#"
.section .note.pvh, "a", @note
.balign 4
.long 4
.long 4
.long 18
.asciz "Xen"
.balign 4
.long _start32
.balign 4

.section .data.boot, "aw"
.balign 4096
.global boot_pml4, boot_gdt
boot_pml4: .fill 512, 8, 0
boot_pdpt: .fill 512, 8, 0
boot_pd: .fill 2048, 8, 0
.balign 8
boot_gdt:
	.quad 0
	.quad 0x00af9a000000ffff
	.quad 0x00cf92000000ffff
boot_gdt_end:
boot_gdtr:
	.word boot_gdt_end - boot_gdt - 1
	.quad boot_gdt

.section .bss.boot, "aw", @nobits
.balign 16
boot_stack: .skip 1 << 20
.global boot_stack_top
boot_stack_top:

.section .text.boot, "ax"
.code32
.global _start32
_start32:
	cli
	mov %ebx, %esi
	# 2048 2 MiB pages: present, writable, huge
	mov $boot_pd, %edi
	xor %ecx, %ecx
1:	mov %ecx, %eax
	shl $21, %eax
	or $0x83, %eax
	mov %eax, (%edi,%ecx,8)
	movl $0, 4(%edi,%ecx,8)
	inc %ecx
	cmp $2048, %ecx
	jne 1b
	# the 4 page directories, one per GiB
	mov $boot_pd + 3, %eax
	mov %eax, boot_pdpt
	add $4096, %eax
	mov %eax, boot_pdpt + 8
	add $4096, %eax
	mov %eax, boot_pdpt + 16
	add $4096, %eax
	mov %eax, boot_pdpt + 24
	mov $boot_pdpt + 3, %eax
	mov %eax, boot_pml4
	mov $boot_pml4, %eax
	mov %eax, %cr3
	# PAE, OSFXSR, OSXMMEXCPT
	mov %cr4, %eax
	or $(1 << 5) | (1 << 9) | (1 << 10), %eax
	mov %eax, %cr4
	# EFER: long mode & syscall
	mov $0xC0000080, %ecx
	rdmsr
	or $(1 << 8) | 1, %eax
	wrmsr
	# paging, protected mode, FPU monitor; no FPU emulation
	mov %cr0, %eax
	and $~(1 << 2), %eax
	or $(1 << 31) | (1 << 1) | 1, %eax
	mov %eax, %cr0
	lgdt boot_gdtr
	ljmp $0x08, $start64

.code64
start64:
	mov $0x10, %ax
	mov %ax, %ds
	mov %ax, %es
	mov %ax, %ss
	xor %ax, %ax
	mov %ax, %fs
	mov %ax, %gs
	fninit
	mov $__bss_start, %rdi
	mov $__bss_end, %rcx
	sub %rdi, %rcx
	xor %eax, %eax
	rep stosb
	mov $boot_stack_top, %rsp
	mov %esi, %edi
	call kmain
2:	hlt
	jmp 2b
"#,
	options(att_syntax)
);
