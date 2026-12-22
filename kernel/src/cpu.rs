// What each core needs set up for interrupts: a GDT with a TSS, whose IST gives interrupts
// a stack of their own, & its local APIC, whose timer interrupts the running thread.
// Interrupts can't use the thread's stack: in ring 0 they'd push over its red zone
use crate::cores::{MAX, me};
use crate::{serial, time};
use core::arch::asm;

static mut PER_10MS: u32 = 0;

const APIC: usize = 0xfee0_0000;
const APIC_ID: usize = 0x20;
const APIC_EOI: usize = 0xb0;
const APIC_SVR: usize = 0xf0;
const APIC_ICR: usize = 0x300;
const APIC_ICR_TO: usize = 0x310;
const APIC_TIMER: usize = 0x320;
const APIC_INIT: usize = 0x380;
const APIC_COUNT: usize = 0x390;
const APIC_DIV: usize = 0x3e0;

pub const TIMER_VECTOR: usize = 32;
const MAIL_VECTOR: usize = 33;
const SPURIOUS_VECTOR: usize = 0xff;
// how often the running thread is switched out
const SLICE_MS: u64 = 10;
const IST_SIZE: usize = 16 << 10;

#[repr(C, packed)]
struct Tss {
	_r0: u32,
	rsp: [u64; 3],
	_r1: u64,
	ist: [u64; 7],
	_r2: u64,
	_r3: u16,
	iomap: u16,
}

static mut TSS: [Tss; MAX] = [const { Tss { _r0: 0, rsp: [0; 3], _r1: 0, ist: [0; 7], _r2: 0, _r3: 0, iomap: 104 } }; MAX];
// null, code 0x08, data 0x10, the TSS at 0x18 (two entries)
static mut GDT: [[u64; 5]; MAX] = [[0, 0x00af9a000000ffff, 0x00cf92000000ffff, 0, 0]; MAX];

#[repr(align(16))]
struct Ist(#[allow(dead_code)] [u8; IST_SIZE]);
static mut IST: [Ist; MAX] = [const { Ist([0; IST_SIZE]) }; MAX];

fn apic(reg: usize) -> *mut u32 {
	(APIC + reg) as *mut u32
}

pub fn eoi() {
	unsafe { apic(APIC_EOI).write_volatile(0) };
}

pub fn id() -> u32 {
	unsafe { apic(APIC_ID).read_volatile() >> 24 }
}

// Sends an interrupt to the core with this APIC id
fn ipi(to: u32, what: u32) {
	unsafe {
		// until the last one has gone
		while apic(APIC_ICR).read_volatile() & 1 << 12 != 0 {
			core::hint::spin_loop();
		}
		apic(APIC_ICR_TO).write_volatile(to << 24);
		apic(APIC_ICR).write_volatile(what);
	}
}

// Tells a core it has mail
pub fn interrupt(to: u32) {
	ipi(to, 1 << 14 | MAIL_VECTOR as u32);
}

// To all cores but this: 3 << 18
pub fn reset_others() {
	ipi(0, 3 << 18 | 1 << 14 | 5 << 8);
}

// Has them start in 16 bit mode at this address, under 1 MiB
pub fn start_others(at: usize) {
	ipi(0, 3 << 18 | 1 << 14 | 6 << 8 | (at >> 12) as u32);
}

core::arch::global_asm!(
	r#"
.section .text
spurious:
	iretq
"#,
	options(att_syntax)
);

unsafe extern "C" {
	fn spurious();
}

// Sets up this core & starts its timer. entry is where its interrupts go: the timer's & the one for mail
pub fn init(entry: u64) {
	unsafe {
		let tss = &raw mut TSS[me()];
		(*tss).ist[0] = (&raw const IST[me()] as usize + IST_SIZE) as u64;
		let a = tss as u64;
		let gdt = &mut *(&raw mut GDT[me()]);
		// a 64 bit TSS: present, type 9, limit 103
		gdt[3] = 103 | (a & 0xff_ffff) << 16 | 0x89 << 40 | (a >> 24 & 0xff) << 56;
		gdt[4] = a >> 32;
		let mut ptr = [0u8; 10];
		ptr[..2].copy_from_slice(&(size_of::<[u64; 5]>() as u16 - 1).to_le_bytes());
		ptr[2..].copy_from_slice(&(gdt.as_ptr() as u64).to_le_bytes());
		asm!("lgdt [{}]", "ltr {:x}", in(reg) ptr.as_ptr(), in(reg) 0x18u16);

		if me() == 0 {
			// the old PICs stay quiet
			serial::outb(0x21, 0xff);
			serial::outb(0xa1, 0xff);

			crate::idt::set(TIMER_VECTOR, entry, 1);
			crate::idt::set(MAIL_VECTOR, entry, 1);
			crate::idt::set(SPURIOUS_VECTOR, spurious as *const () as u64, 1);
		}
		apic(APIC_SVR).write_volatile(0x100 | SPURIOUS_VECTOR as u32);
		apic(APIC_DIV).write_volatile(3); // count every 16 bus cycles
		if me() != 0 {
			// core 0 has measured the rate
			return slices();
		}
		// count down for a while to learn the rate, with the timer masked
		apic(APIC_TIMER).write_volatile(1 << 16);
		apic(APIC_INIT).write_volatile(u32::MAX);
		let t0 = time::rdtsc();
		while time::rdtsc() - t0 < time::hz() / 100 {}
		let per_10ms = u32::MAX - apic(APIC_COUNT).read_volatile();
		PER_10MS = per_10ms;
		slices();
	}
}

// Sets the timer to go each SLICE_MS
unsafe fn slices() {
	unsafe {
		apic(APIC_TIMER).write_volatile(1 << 17 | TIMER_VECTOR as u32);
		apic(APIC_INIT).write_volatile((PER_10MS as u64 * SLICE_MS / 10).max(1) as u32);
	}
}

// Halts until there's mail or the timer goes, set for ns from now. It can end sooner, so look again after
pub fn idle(ns: u64) {
	unsafe {
		let count = (ns as u128 * PER_10MS as u128 / 10_000_000).clamp(1, u32::MAX as u128);
		// once, not each time it's counted down
		apic(APIC_TIMER).write_volatile(TIMER_VECTOR as u32);
		apic(APIC_INIT).write_volatile(count as u32);
		// the timer's code must leave the thread's kernel stack alone, as we're on it: see timer_entry.
		// sti takes effect after hlt starts, so the timer can't go unseen between them
		asm!("movq $1, %gs:16", "sti", "hlt", "cli", "movq $0, %gs:16", options(att_syntax));
		slices();
	}
}
