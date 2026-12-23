# the seed: boots with nothing under it, & runs raw wasm.
# hex.sh turns this into seed.hex, which hex turns into the seed. So comments after code
# can't have digits or any of : ; < = > ? as hex would read them.
#
# QEMU starts it in 32 bit mode, all memory flat, with the tape in memory as the initrd.
# The tape is texts, with a zero byte between them. hex reads the first & writes a program, which reads the next, & so on.
# What a program writes is run as wasm if it starts as wasm does, else it's machine code & gets jumped to,
# with its address in eax, the hvm_start_info in ebx & the rest of the tape in edi.
#
# Each function is compiled to x86 just before the program runs. The wasm stack is the x86 stack.
# A function's args are pushed in order, it takes them off, & leaves its result.
# Its frame, from ebp: params above, 256 words for esp at the start of each open block, then locals.
# Only i32 & one result at most. An instruction that isn't in optab traps, which exits QEMU with 3.
# Addresses aren't checked, & wrap at 4 GiB, so a program can reach all memory.
.code32
.set B, 0x100000	# where the seed is loaded

.set VARS, 0x110000
.set TAPE, VARS		# where the next read starts
.set TEND, VARS+4	# where the tape ends
.set INFO, VARS+8	# hvm_start_info
.set REC, VARS+12	# this program's output: its length, then the bytes
.set OUTP, VARS+16	# where the next write goes
.set MEND, VARS+20	# where the module ends
.set FUNCP, VARS+24	# the next function to declare
.set CODEP, VARS+28	# the next function to compile
.set GLOBP, VARS+32	# the next global
.set TYPEP, VARS+36	# the next type
.set START, VARS+40	# the number of _start
.set NP, VARS+44	# how many params the function being compiled has
.set CTRL, 0x120000	# open blocks, 16 bytes each: loop's start or 0, list of jumps to the end, results, if's jump to else
.set TYPES, 0x130000	# 8 bytes each: params, results
.set FUNCS, 0x140000	# 8 bytes each: address, type
.set GLOBS, 0x160000
.set STACK, 0x400000	# its top
.set CODE, 0x400000
.set OUT, 0x800000	# what each program wrote, one after another, each with its length before it. Ends with a 0
.set MEM, 0x1000000	# the program's memory
.set MEMLEN, 0x3000000

s:
	.byte 0x7f, 0x45, 0x4c, 0x46, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0	# elf, little endian
	.short 2, 3			# a program, for an Intel CPU
	.long 1, B+(start-s), ph-s, 0, 0	# start, program headers
	.short 52, 32, 2, 0, 0, 0	# header sizes, two program headers
ph:	.long 1, 0, B, B, end-s, end-s, 7, 4096	# load all of it at one MiB
	.long 4, note-s, B+(note-s), B+(note-s), 20, 20, 4, 4	# the note
note:	.long 4, 4, 18, 0x6e6558	# Xen, says where to start in PVH
	.long B+(start-s)

start:
	cld
	mov $STACK, %esp
	mov %ebx, INFO
	cmpl $0, 12(%ebx)		# is there a tape
	je trap
	mov 16(%ebx), %eax
	mov (%eax), %ecx		# its place
	mov %ecx, TAPE
	add 8(%eax), %ecx		# & length
	mov %ecx, TEND
	movl $OUT, REC
	mov $B+(hexmod-s), %esi
	mov $hexend-hexmod, %ecx

# run the module at esi, of ecx bytes
next:
	add %esi, %ecx
	mov %ecx, MEND
	xor %eax, %eax			# clear the memory
	mov $MEM, %edi
	mov $MEMLEN/4, %ecx
	rep stosl
	movl $TYPES, TYPEP		# start all tables
	movl $FUNCS, FUNCP
	movl $FUNCS, CODEP
	movl $GLOBS, GLOBP
	mov REC, %ebx			# no output so far
	mov %eax, (%ebx)
	add $4, %ebx
	mov %ebx, OUTP
	mov $CODE, %edi			# from here edi is where code goes
	add $8, %esi			# & esi what is read, after the wasm header
section:
	cmp MEND, %esi
	jae run
	xor %eax, %eax
	lodsb
	push %eax
	call leb			# its length
	add %esi, %eax
	pop %edx
	push %eax			# where the next one is
	cmp $11, %edx
	ja 3f
	movzwl B+(sects-s)(,%edx,2), %edx
	add $B, %edx
	call leb			# how many items
	mov %eax, %ecx
	jecxz 3f
2:	push %ecx			# read each
	push %edx
	call *%edx
	pop %edx
	pop %ecx
	loop 2b
3:	pop %esi
	jmp section

run:
	mov START, %eax
	call *FUNCS(,%eax,8)
	mov REC, %ebx
	mov OUTP, %eax
	lea 4(%ebx), %esi		# what it wrote is next
	mov %eax, %ecx
	sub %esi, %ecx
	jz trap				# it wrote nothing
	mov %ecx, (%ebx)
	mov %eax, REC
	mov TAPE, %edi			# go past the end of its text
1:	cmp TEND, %edi
	jae 2f
	cmpb $0, (%edi)
	lea 1(%edi), %edi
	jne 1b
2:	mov %edi, TAPE
	cmpl $0x6d736100, (%esi)	# is it wasm
	je next
	mov INFO, %ebx
	mov %esi, %eax
	jmp *%eax

# stop QEMU with an error
trap:
	mov $1, %al
	mov $0xf4, %edx
	out %al, %dx
1:	hlt
	jmp 1b

# read a LEB number at esi to eax. Changes ebx, ecx
leb:
	push %edx
	xor %eax, %eax
	xor %ecx, %ecx
1:	movzbl (%esi), %ebx
	inc %esi
	mov %ebx, %edx
	and $0x7f, %edx
	shl %cl, %edx
	or %edx, %eax
	add $7, %ecx
	test $0x80, %bl
	jnz 1b
	pop %edx
	ret
# the same for a signed one
sleb:
	call leb
	cmp $32, %ecx
	jae 1f
	test $0x40, %bl
	jz 1f
	or $-1, %ebx			# fill in the sign
	shl %cl, %ebx
	or %ebx, %eax
1:	ret

# what reads an item of each section
sects:
	.short none-s, type-s, import-s, func-s, none-s, none-s	# custom type import function table memory
	.short global-s, export-s, none-s, none-s, code-s, data-s	# global export start elem code data

type:
	mov TYPEP, %ebx
	addl $8, TYPEP
	lodsw				# func, count of params
	movzbl %ah, %eax
	mov %eax, (%ebx)
	add %eax, %esi
	xor %eax, %eax
	lodsb				# count of results
	mov %eax, 4(%ebx)
	add %eax, %esi
	ret

import:
	xor %eax, %eax
	lodsb				# skip the module name
	add %eax, %esi
	lodsb
	mov 3(%esi), %ebx		# the name after fd and its underscore
	add %eax, %esi
	lodsb
	test %al, %al			# only functions
	jnz trap
	mov $B+(fdread-s), %edx
	cmp $0x64616572, %ebx		# read
	je 1f
	mov $B+(fdwrite-s), %edx
	cmp $0x74697277, %ebx		# writ
	je 1f
	mov $B+(trap-s), %edx		# others trap if called
1:	call func
	mov FUNCP, %eax
	mov %eax, CODEP
	ret

func:
	call leb			# its type
	lea TYPES(,%eax,8), %eax
	mov FUNCP, %ebx
	mov %edx, (%ebx)
	mov %eax, 4(%ebx)
	addl $8, FUNCP
	ret

global:
	lodsw				# skip its type
	call constant
	mov GLOBP, %ebx
	mov %eax, (%ebx)
	addl $4, GLOBP
	ret

# a const & end
constant:
	lodsb
	cmp $0x41, %al
	jne trap
	call sleb
	inc %esi
	ret

export:
	xor %eax, %eax
	lodsb				# skip its name
	add %eax, %esi
	lodsb
	mov %eax, %edx
	call leb
	test %edx, %edx
	jnz 1f
	mov %eax, START			# the only function is the one to start
1:	ret

data:
	lodsb
	test %al, %al
	jnz trap
	call constant
	push %edi
	lea MEM(%eax), %edi
	call leb
	mov %eax, %ecx
	rep movsb
	pop %edi
none:	ret

code:
	call leb			# skip its length
	mov CODEP, %ebx
	addl $8, CODEP
	mov %edi, (%ebx)
	mov 4(%ebx), %ebx
	mov (%ebx), %eax
	mov %eax, NP
	mov 4(%ebx), %edx		# results
	mov $0x81e58955, %eax		# push ebp, mov ebp esp, sub esp
	stosl
	mov $0xec, %al
	stosb
	mov $1024, %eax
	stosl
	call leb			# locals
	mov %eax, %ecx
	jecxz 2f
1:	push %ecx
	call leb			# how many
	inc %esi
	mov %eax, %ecx
	mov $0x6a, %eax			# push zero for each
	rep stosw
	pop %ecx
	loop 1b
2:	mov %edx, %eax
	mov $CTRL-16, %ebp		# from here ebp is the innermost block
	call open
3:	call op
	cmp $CTRL, %ebp			# go on till the outermost one ends
	jae 3b
	mov CTRL+8, %edx		# results
	mov $0x58, %al			# pop eax if there is one
	call ifres
	mov $0xc48159c9, %eax		# leave, pop ecx, add esp
	stosl
	mov NP, %eax
	shl $2, %eax
	stosl
	mov $0x50, %al			# push eax if there is one
	call ifres
	mov $0xe1ff, %eax		# jump to ecx
	stosw
	ret

# write the byte al if there are results in edx, else a nop
ifres:
	test %edx, %edx
	jnz 1f
	mov $0x90, %al
1:	stosb
	ret

# compile an instruction
op:
	xor %eax, %eax
	lodsb
	lea -0x46(%eax), %ecx
	cmp $10, %ecx
	jae find
	mov $0xc8395859, %eax		# compare. pop ecx, pop eax, cmp eax ecx
	stosl
	mov $0x0fc0000f, %eax		# set al
	mov B+(conds-s)(%ecx), %ah
	stosl
	mov $0x50c0b6, %eax		# widen it to eax, push eax
	stosl
	dec %edi
	ret
# look for the instruction eax in optab
find:
	mov $B+(optab-s), %ebx
1:	cmp %al, (%ebx)
	je 2f
	movzbl 3(%ebx), %ecx
	lea 4(%ebx,%ecx), %ebx
	movzbl (%ebx), %ecx
	lea 1(%ebx,%ecx), %ebx
	cmp $B+(opend-s), %ebx
	jb 1b
	jmp trap
2:	movzwl 1(%ebx), %edx
	add $B, %edx
	add $3, %ebx
	call bytes
	push %ebx
	call *%edx
	pop %ebx
# write the bytes at ebx, which start with their count
bytes:
	push %esi
	mov %ebx, %esi
	xor %eax, %eax
	lodsb
	mov %eax, %ecx
	rep movsb
	mov %esi, %ebx
	pop %esi
	ret

# what writes the operand of an instruction
const:
	call sleb
	stosl
	ret
local:
	call leb
	mov NP, %ecx
	sub %eax, %ecx
	lea 4(,%ecx,4), %eax		# params are above ebp
	test %ecx, %ecx
	jg 1f
	sub $1032, %eax			# others are under the blocks
1:	stosl
	ret
globl:
	call leb
	lea GLOBS(,%eax,4), %eax
	stosl
	ret
callf:
	call leb
	lea FUNCS(,%eax,8), %eax
	stosl
	ret
mem:
	call leb			# skip align
	call leb
	add $MEM, %eax
	stosl
	ret
more:
	xor %eax, %eax
	lodsb
	add $0xe0, %eax			# those after the fc prefix are from here in optab
	jmp find
skip2:	inc %esi
skip1:	inc %esi
	ret

# blocks
block:
	call blocktype
# open a block with eax results
open:
	add $16, %ebp
	cmp $CTRL+4096, %ebp		# there is room for so many
	jae trap
	mov %eax, 8(%ebp)
	xor %eax, %eax
	mov %eax, (%ebp)
	mov %eax, 4(%ebp)
	mov %eax, 12(%ebp)
	mov $0xa589, %eax		# keep esp in its word of the frame
	stosw
	mov %ebp, %ebx
# write where in the frame the block ebx keeps esp
slot:
	mov $CTRL, %eax
	sub %ebx, %eax
	sar $2, %eax
	sub $4, %eax
	stosl
	ret
blocktype:
	xor %eax, %eax
	lodsb
	test $0x40, %al			# types by number are not done
	jz trap
	sub $0x40, %eax			# none
	jz 1f
	mov $1, %eax
1:	ret
loop:
	inc %esi
	xor %eax, %eax			# a jump to it brings no result
	call open
	mov %edi, (%ebp)
	ret
if:
	call blocktype
	call open
	mov $0x840fc985, %eax		# test ecx ecx, jump if zero
	stosl
	mov %edi, 12(%ebp)
	stosl
	ret
else:
	mov %ebp, %ebx
	call jump
toelse:
	xor %edx, %edx
	xchg %edx, 12(%ebp)
	test %edx, %edx
	jz 1f
# make the jump with its operand at edx come here
patch:
	lea -4(%edi), %eax
	sub %edx, %eax
	mov %eax, (%edx)
1:	ret
fin:
	mov 4(%ebp), %edx		# all jumps to the end
1:	test %edx, %edx
	jz 2f
	mov (%edx), %ecx
	call patch
	mov %ecx, %edx
	jmp 1b
2:	call toelse			# an if with no else
	sub $16, %ebp
	ret

return:
	mov $CTRL, %ebx
	jmp leave
br:
	call leb
	shl $4, %eax
	mov %ebp, %ebx
	sub %eax, %ebx
# go to the label of the block ebx. This is always thirteen bytes, which br_if skips
leave:
	mov 8(%ebx), %edx
	mov $0x58, %al			# keep the result in eax
	call ifres
	mov $0xa58b, %eax		# esp as it was
	stosw
	call slot
	mov $0x50, %al
	call ifres
jump:
	mov $0xe9, %al
	stosb
	mov (%ebx), %eax
	test %eax, %eax
	jz 1f
	sub %edi, %eax			# back to the loop
	sub $4, %eax
	stosl
	ret
1:	mov %edi, %eax			# not known yet, so it goes in the list
	xchg %eax, 4(%ebx)
	stosl
	ret

# what programs call. pusha takes thirty two bytes, then come the return address & args, last one first
fdread:
	pusha
	mov 44(%esp), %eax		# the iovec
	mov MEM(%eax), %edi
	mov MEM+4(%eax), %ecx
	add $MEM, %edi
	mov %edi, %ebx
	mov TAPE, %esi
	jecxz 2f
1:	cmp TEND, %esi
	jae 2f
	cmpb $0, (%esi)			# the text ends here
	je 2f
	movsb
	loop 1b
2:	mov %esi, TAPE
	sub %ebx, %edi
	mov 36(%esp), %eax		# how many bytes
	mov %edi, MEM(%eax)
	movl $0, 48(%esp)		# the result goes where the first arg was
	popa
	ret $12
fdwrite:
	pusha
	mov 36(%esp), %ebp
	movl $0, MEM(%ebp)
	mov 44(%esp), %ebx		# iovecs
1:	decl 40(%esp)
	js 5f
	mov MEM(%ebx), %esi
	mov MEM+4(%ebx), %ecx
	add $8, %ebx
	add %ecx, MEM(%ebp)
	add $MEM, %esi
	mov OUTP, %edi
	cmpl $1, 48(%esp)
	jne 2f
	rep movsb			# to the output
	mov %edi, OUTP
	jmp 1b
2:	jecxz 1b			# or to the serial port
3:	mov $0x3fd, %edx
4:	in %dx, %al			# wait till it takes a byte
	test $0x20, %al
	jz 4b
	mov $0x3f8, %edx
	outsb
	loop 3b
	jmp 1b
5:	movl $0, 48(%esp)
	popa
	ret $12
memcopy:
	pop %edx
	pop %ecx
	pop %esi
	pop %edi
	add $MEM, %esi
	add $MEM, %edi
	cmp %esi, %edi
	jbe 1f
	lea -1(%esi,%ecx), %esi		# from the end, as they may overlap
	lea -1(%edi,%ecx), %edi
	std
1:	rep movsb
	cld
	jmp *%edx
memfill:
	pop %edx
	pop %ecx
	pop %eax
	pop %edi
	add $MEM, %edi
	rep stosb
	jmp *%edx

# the condition in x86 of each compare
conds:
	.byte 0x94, 0x95, 0x9c, 0x92, 0x9f, 0x97, 0x9e, 0x96, 0x9d, 0x93	# eq ne lts ltu gts gtu les leu ges geu

# each instruction: its byte, what writes its operand, a count & bytes before the operand, a count & bytes after
optab:
	.byte 0x00; .short none-s; .byte 7, 0xb8; .long B+(trap-s); .byte 0xff, 0xd0, 0	# unreachable
	.byte 0x02; .short block-s; .byte 0, 0	# block
	.byte 0x03; .short loop-s; .byte 0, 0	# loop
	.byte 0x04; .short if-s; .byte 1, 0x59, 0	# if. pop ecx
	.byte 0x05; .short else-s; .byte 0, 0	# else
	.byte 0x0b; .short fin-s; .byte 0, 0	# end
	.byte 0x0c; .short br-s; .byte 0, 0	# br
	.byte 0x0d; .short br-s; .byte 5, 0x59, 0x85, 0xc9, 0x74, 13, 0	# br_if. pop ecx, test ecx ecx, skip br if zero
	.byte 0x0f; .short return-s; .byte 0, 0	# return
	.byte 0x10; .short callf-s; .byte 2, 0xff, 0x15, 0	# call. through FUNCS
	.byte 0x1a; .short none-s; .byte 1, 0x58, 0	# drop. pop eax
	.byte 0x1b; .short none-s; .byte 9, 0x59, 0x58, 0x85, 0xc9, 0x75, 3, 0x89, 0x04, 0x24, 0	# select. pop ecx, pop eax, unless ecx is zero skip, mov top eax
	.byte 0x20; .short local-s; .byte 2, 0xff, 0xb5, 0	# local.get. push
	.byte 0x21; .short local-s; .byte 2, 0x8f, 0x85, 0	# local.set. pop
	.byte 0x22; .short local-s; .byte 4, 0x58, 0x50, 0x89, 0x85, 0	# local.tee. pop eax, push eax, mov
	.byte 0x23; .short globl-s; .byte 2, 0xff, 0x35, 0	# global.get. push
	.byte 0x24; .short globl-s; .byte 2, 0x8f, 0x05, 0	# global.set. pop
	.byte 0x28; .short mem-s; .byte 3, 0x58, 0xff, 0xb0, 0	# load. pop eax, push from there
	.byte 0x2d; .short mem-s; .byte 4, 0x58, 0x0f, 0xb6, 0x80, 1, 0x50	# load a byte. pop eax, movzx eax, push eax
	.byte 0x2f; .short mem-s; .byte 4, 0x58, 0x0f, 0xb7, 0x80, 1, 0x50	# load two bytes
	.byte 0x36; .short mem-s; .byte 4, 0x59, 0x58, 0x89, 0x88, 0	# store. pop ecx, pop eax, mov there ecx
	.byte 0x3a; .short mem-s; .byte 4, 0x59, 0x58, 0x88, 0x88, 0	# store a byte
	.byte 0x41; .short const-s; .byte 1, 0x68, 0	# const. push
	.byte 0x45; .short none-s; .byte 9, 0x59, 0x31, 0xc0, 0x85, 0xc9, 0x0f, 0x94, 0xc0, 0x50, 0	# eqz. pop ecx, xor eax eax, test ecx ecx, sete al, push eax
	.byte 0x6a; .short none-s; .byte 4, 0x59, 0x01, 0x0c, 0x24, 0	# add. pop ecx, add top ecx
	.byte 0x6b; .short none-s; .byte 4, 0x59, 0x29, 0x0c, 0x24, 0	# sub
	.byte 0x6c; .short none-s; .byte 6, 0x59, 0x58, 0x0f, 0xaf, 0xc1, 0x50, 0	# mul. pop ecx, pop eax, imul eax ecx, push eax
	.byte 0x71; .short none-s; .byte 4, 0x59, 0x21, 0x0c, 0x24, 0	# and
	.byte 0x72; .short none-s; .byte 4, 0x59, 0x09, 0x0c, 0x24, 0	# or
	.byte 0x73; .short none-s; .byte 4, 0x59, 0x31, 0x0c, 0x24, 0	# xor
	.byte 0x74; .short none-s; .byte 4, 0x59, 0xd3, 0x24, 0x24, 0	# shl. pop ecx, shl top cl
	.byte 0x75; .short none-s; .byte 4, 0x59, 0xd3, 0x3c, 0x24, 0	# shr_s
	.byte 0x76; .short none-s; .byte 4, 0x59, 0xd3, 0x2c, 0x24, 0	# shr_u
	.byte 0xfc; .short more-s; .byte 0, 0	# what has a second byte
	.byte 0xea; .short skip2-s; .byte 7, 0xb8; .long B+(memcopy-s); .byte 0xff, 0xd0, 0	# memory.copy. call it
	.byte 0xeb; .short skip1-s; .byte 7, 0xb8; .long B+(memfill-s); .byte 0xff, 0xd0, 0	# memory.fill. call it
opend:

hexmod:	.incbin "boot/hex.wasm"	# hex.wasm, see hex.hex
hexend:
end:
