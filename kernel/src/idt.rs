// CPU exceptions print where they happened & stop the machine.
// Interrupts (the timer, see task.rs) are set with set()
use core::arch::{asm, global_asm};

// Each stub pushes an error code if the CPU didn't, then its vector
global_asm!(
	r#"
.macro stub n
fault\n:
.if \n == 8 || (\n >= 10 && \n <= 14) || \n == 17 || \n == 21 || \n == 29 || \n == 30
.else
	push $0
.endif
	push $\n
	jmp fault_common
.endm

.macro stubaddr n
	.quad fault\n
.endm

.section .text
.altmacro
.set i, 0
.rept 32
	stub %i
	.set i, i + 1
.endr

fault_common:
	cld
	push %rax
	push %rbx
	push %rcx
	push %rdx
	push %rsi
	push %rdi
	push %rbp
	push %r8
	push %r9
	push %r10
	push %r11
	push %r12
	push %r13
	push %r14
	push %r15
	mov %rsp, %rdi
	and $-16, %rsp
	call fault
1:	hlt
	jmp 1b

.section .rodata
.balign 8
.global fault_stubs
fault_stubs:
.set i, 0
.rept 32
	stubaddr %i
	.set i, i + 1
.endr
"#,
	options(att_syntax)
);

#[repr(C)]
pub struct Frame {
	r: [u64; 15], // r15 .. rax
	vector: u64,
	code: u64,
	rip: u64,
	cs: u64,
	rflags: u64,
	rsp: u64,
}

const NAMES: [&str; 32] = [
	"divide error", "debug", "nmi", "breakpoint", "overflow", "bound", "invalid opcode", "no fpu",
	"double fault", "", "bad tss", "no segment", "stack fault", "general protection", "page fault", "",
	"fpu error", "alignment", "machine check", "simd error", "virtualization", "control protection", "", "",
	"", "", "", "", "", "", "", "",
];

#[unsafe(no_mangle)]
extern "C" fn fault(f: &Frame) -> ! {
	crate::cores::stop_others();
	let cr2: u64;
	unsafe { asm!("mov {}, cr2", out(reg) cr2) };
	crate::kprintln!(
		"\nwaxos: {} (vector {}, code {:#x}) at rip {:#x} rsp {:#x} cr2 {:#x}",
		NAMES[f.vector as usize & 31],
		f.vector,
		f.code,
		f.rip,
		f.rsp,
		cr2
	);
	let names = ["r15", "r14", "r13", "r12", "r11", "r10", "r9", "r8", "rbp", "rdi", "rsi", "rdx", "rcx", "rbx", "rax"];
	for (n, v) in names.iter().zip(f.r.iter()) {
		crate::kprintln!("  {n} {v:#x}");
	}
	crate::exit(3)
}

#[repr(C, packed)]
struct Gate {
	lo: u16,
	sel: u16,
	ist: u8,
	attr: u8,
	mid: u16,
	hi: u32,
	zero: u32,
}

static mut IDT: [Gate; 256] = [const { Gate { lo: 0, sel: 0, ist: 0, attr: 0, mid: 0, hi: 0, zero: 0 } }; 256];

unsafe extern "C" {
	static fault_stubs: [u64; 32];
}

fn gate(a: u64, ist: u8) -> Gate {
	Gate { lo: a as u16, sel: 0x08, ist, attr: 0x8e, mid: (a >> 16) as u16, hi: (a >> 32) as u32, zero: 0 }
}

// Sends interrupt vector v to code at a, on stack ist of the TSS's (0 for the current stack)
pub fn set(v: usize, a: u64, ist: u8) {
	unsafe { (*core::ptr::addr_of_mut!(IDT))[v] = gate(a, ist) };
}

pub fn init() {
	unsafe {
		let idt = &mut *core::ptr::addr_of_mut!(IDT);
		for (i, g) in idt.iter_mut().take(32).enumerate() {
			*g = gate(fault_stubs[i], 0);
		}
	}
	load();
}

// Has this core use the table, which all share
pub fn load() {
	unsafe {
		let idt = &*core::ptr::addr_of!(IDT);
		let ptr: [u8; 10] = {
			let mut p = [0u8; 10];
			p[..2].copy_from_slice(&(size_of::<[Gate; 256]>() as u16 - 1).to_le_bytes());
			p[2..].copy_from_slice(&(idt.as_ptr() as u64).to_le_bytes());
			p
		};
		asm!("lidt [{}]", in(reg) ptr.as_ptr());
	}
}
