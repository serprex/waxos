// The cores. Each has its own threads (task.rs) & owns what it alone touches; core 0 has the files too.
// They ask each other for things by mail. A mailbox is a list that any core adds to & its owner takes whole.
// An interrupt tells the owner there's mail; it's read when the core next picks a thread
use crate::{cpu, idt, mem, sys, task, time};
use alloc::boxed::Box;
use alloc::vec::Vec;
use core::arch::{asm, global_asm};
use core::ptr::null_mut;
use core::sync::atomic::{AtomicBool, AtomicPtr, AtomicU16, AtomicU32, AtomicUsize, Ordering::{Acquire, Relaxed, Release, SeqCst}};

pub const MAX: usize = 32;
// where the other cores start, in 16 bit mode, so it's under 1 MiB. Nothing else is kept there once we're booted
const START: usize = 0x8000;

// how long a core with nothing to do looks for mail before it halts, in ns
const LOOK: u64 = 50_000;

pub enum Mail {
	// a syscall for core 0, which answers in it
	Call(*const task::Ask),
	// the Ask that thread tid waits for has its answer
	Answer(usize),
	// a thread to run
	Thread(Box<task::Thread>),
	// wake up to n threads waiting on this address
	Wake(usize, usize),
	// thread tid's wait is to end, if it's here
	Interrupt(usize),
	// memory core 0 can have back, from & to
	Free(usize, usize),
}

struct Letter {
	next: *mut Letter,
	mail: Mail,
}

// What other cores can see of a core. Aligned so that two cores don't share a cache line
#[repr(align(128))]
pub struct Core {
	mail: AtomicPtr<Letter>,
	apic: AtomicU32,
	// whether it's looking for mail, so it needs no interrupt
	looking: AtomicBool,
	// about how many threads it has to run. Only a hint
	pub busy: AtomicUsize,
	// how many threads wait on futexes, by hash of the address
	pub waits: [AtomicU16; 64],
}

static CORES: [Core; MAX] = [const {
	Core { mail: AtomicPtr::new(null_mut()), apic: AtomicU32::new(0), looking: AtomicBool::new(false), busy: AtomicUsize::new(0), waits: [const { AtomicU16::new(0) }; 64] }
}; MAX];
// how many run
static COUNT: AtomicUsize = AtomicUsize::new(1);

pub fn all() -> &'static [Core] {
	&CORES[..COUNT.load(Relaxed)]
}

// Which core this is
pub fn me() -> usize {
	let id: usize;
	unsafe { asm!("mov {}, gs:[24]", out(reg) id, options(nostack, readonly, preserves_flags)) };
	id
}

pub fn send(to: usize, mail: Mail) {
	let l = Box::into_raw(Box::new(Letter { next: null_mut(), mail }));
	let b = &CORES[to].mail;
	let mut first = b.load(Relaxed);
	loop {
		// SAFETY: it's ours until it's in the list
		unsafe { (*l).next = first };
		// SeqCst here & in sleep: we add mail then look at looking, it clears looking then looks for mail.
		// One of us must see the other, or the mail waits with no interrupt
		match b.compare_exchange(first, l, SeqCst, Relaxed) {
			Ok(_) => break,
			Err(f) => first = f,
		}
	}
	// with mail there already, whoever sent the first interrupts it
	if first.is_null() && !CORES[to].looking.load(SeqCst) {
		cpu::interrupt(CORES[to].apic.load(Relaxed));
	}
}

// This core's mail, oldest first
pub fn mail() -> Vec<Mail> {
	let b = &CORES[me()].mail;
	let mut out = Vec::new();
	if b.load(Relaxed).is_null() {
		return out;
	}
	let mut l = b.swap(null_mut(), Acquire);
	while !l.is_null() {
		// SAFETY: taken out of the list, so it's ours alone
		let b = unsafe { Box::from_raw(l) };
		l = b.next;
		out.push(b.mail);
	}
	out.reverse();
	out
}

// Called by a core that's about to print why it stops the machine. Only the first gets to
pub fn stop_others() {
	static STOPPED: AtomicUsize = AtomicUsize::new(0);
	if STOPPED.fetch_add(1, Relaxed) > 0 {
		loop {
			unsafe { asm!("cli; hlt") };
		}
	}
}

// Halts until there's mail, or for ns. None is when no thread here has a time to wake at
pub fn sleep(ns: Option<u64>) {
	// look for a while first, as halting & being woken takes longer than most waits
	if all().len() > 1 {
		let c = &CORES[me()];
		c.looking.store(true, Relaxed);
		let (t, most) = (time::mono_ns(), ns.unwrap_or(LOOK).min(LOOK));
		while c.mail.load(Relaxed).is_null() && time::mono_ns() - t < most {
			core::hint::spin_loop();
		}
		c.looking.store(false, SeqCst);
		// after that, as what's sent from here on comes with an interrupt
		if !c.mail.load(SeqCst).is_null() || ns.is_some_and(|n| n <= LOOK) {
			return;
		}
	}
	if let Some(ns) = ns {
		return cpu::idle(ns);
	}
	cpu::idle(1_000_000_000);
}

global_asm!(
	r#"
.section .text
// Copied to START, so jumps & addresses can't be to here. Straight from 16 to 64 bit mode
.global ap_start
.global ap_end
.code16
ap_start:
	cli
	xor %ax, %ax
	mov %ax, %ds
	mov $boot_pml4, %eax
	mov %eax, %cr3
	# as in boot.rs
	mov %cr4, %eax
	or $(1 << 5) | (1 << 9) | (1 << 10), %eax
	mov %eax, %cr4
	mov $0xC0000080, %ecx
	rdmsr
	or $(1 << 8) | 1, %eax
	wrmsr
	lgdtl 0x8000 + ap_gdtr - ap_start
	# caches on, too: they're off after a reset
	mov %cr0, %eax
	and $~((1 << 2) | (1 << 29) | (1 << 30)), %eax
	or $(1 << 31) | (1 << 1) | 1, %eax
	mov %eax, %cr0
	ljmpl $0x08, $ap_start64
.balign 4
ap_gdtr:
	.word 23
	.long boot_gdt
ap_end:

.code64
ap_start64:
	mov $0x10, %ax
	mov %ax, %ds
	mov %ax, %es
	mov %ax, %ss
	xor %ax, %ax
	mov %ax, %fs
	mov %ax, %gs
	fninit
	# our number, then wait for core 0 to give us a stack
	mov $1, %edi
	lock xadd %rdi, ap_count(%rip)
	cmp $32, %rdi
	jae 2f
	lea ap_stacks(%rip), %rax
1:	pause
	mov (%rax,%rdi,8), %rsp
	test %rsp, %rsp
	jz 1b
	call ap_main
2:	hlt
	jmp 2b
"#,
	options(att_syntax)
);

unsafe extern "C" {
	static ap_start: u8;
	static ap_end: u8;
}

// The next core's number
#[unsafe(no_mangle)]
static ap_count: AtomicUsize = AtomicUsize::new(1);
// the top of each core's first kernel stack
#[unsafe(no_mangle)]
static ap_stacks: [AtomicUsize; MAX] = [const { AtomicUsize::new(0) }; MAX];
static READY: AtomicUsize = AtomicUsize::new(1);

#[unsafe(no_mangle)]
extern "C" fn ap_main(id: usize) -> ! {
	idt::load();
	sys::init_core();
	task::init_core(id, ap_stacks[id].load(Acquire) - task::KSTACK);
	CORES[id].apic.store(cpu::id(), Relaxed);
	READY.fetch_add(1, Release);
	// until core 0 has counted us all
	while COUNT.load(Acquire) == 1 {
		core::hint::spin_loop();
	}
	task::run()
}

fn pause(us: u64) {
	let t = time::mono_ns();
	while time::mono_ns() - t < us * 1000 {
		core::hint::spin_loop();
	}
}

// Starts the other cores, from core 0
pub fn start() {
	CORES[0].apic.store(cpu::id(), Relaxed);
	unsafe {
		let (a, b) = (&raw const ap_start, &raw const ap_end);
		core::ptr::copy_nonoverlapping(a, START as *mut u8, b as usize - a as usize);
	}
	// all of them at once, so we needn't know which there are: reset, then start twice, as Intel says
	cpu::reset_others();
	pause(10_000);
	cpu::start_others(START);
	pause(200);
	cpu::start_others(START);
	// those there are have come once none did for 10 ms
	let mut n = 0;
	loop {
		let now = ap_count.load(Relaxed).min(MAX);
		if now == n {
			break;
		}
		n = now;
		pause(10_000);
	}
	for s in &ap_stacks[1..n] {
		s.store(mem::take(task::KSTACK).expect("no memory for a kernel stack") + task::KSTACK, Release);
	}
	while READY.load(Acquire) < n {
		core::hint::spin_loop();
	}
	COUNT.store(n, Release);
}
