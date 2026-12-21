// Entry for the flat waxhost image. The kernel puts argc, argv & envp on the
// stack as Linux would, but there is no ELF header & no auxv. The image is
// one segment at a fixed address, so everything is absolute.
// musl's __libc_start_main is called with an auxv naming one program header:
// the PT_TLS that flat.ld writes at __ptls & crt refers to, so init_tls sets
// up TLS (the .tdata & .tbss the linker script collects) as it would for an
// ELF. The auxv is written over the NULL that ended envp on the kernel stack.
	.text
	.globl _start
	.type _start, @function
_start:
	xor %rbp, %rbp
	mov %rsp, %rdi
	and $-16, %rsp
	call _start_c
	hlt
	.size _start, .-_start

	.globl _start_c
	.type _start_c, @function
_start_c:
	mov (%rdi), %esi		// argc
	lea 8(%rdi), %rdx		// argv
	// find the NULL that ends envp
	lea 8(%rdx,%rsi,8), %rcx
1:	cmpq $0, (%rcx)
	je 2f
	add $8, %rcx
	jmp 1b
2:	add $8, %rcx			// rcx: where auxv starts
	movq $3, 0(%rcx)		// AT_PHDR
	mov $__ptls, %rax
	mov %rax, 8(%rcx)
	movq $4, 16(%rcx)		// AT_PHENT
	movq $56, 24(%rcx)
	movq $5, 32(%rcx)		// AT_PHNUM
	movq $1, 40(%rcx)
	movq $6, 48(%rcx)		// AT_PAGESZ
	movq $4096, 56(%rcx)
	movq $0, 64(%rcx)		// AT_NULL
	movq $0, 72(%rcx)
	mov $wax_main, %rdi
	xor %ecx, %ecx			// init
	xor %r8d, %r8d			// fini
	xor %r9d, %r9d			// rtld_fini
	push $0				// stack_end, & keep rsp 16-aligned at the call
	call __libc_start_main
	hlt
	.size _start_c, .-_start_c

	.section .note.GNU-stack,"",@progbits
