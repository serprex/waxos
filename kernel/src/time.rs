// Time from the TSC, which counts CPU cycles. Its rate is measured against the PIT at boot,
// & the wall clock is the CMOS clock's at boot plus TSC time since
use crate::serial::{inb, outb};

static mut TSC_HZ: u64 = 1_000_000_000;
static mut TSC0: u64 = 0;
static mut UNIX0: u64 = 0;

pub fn rdtsc() -> u64 {
	unsafe { core::arch::x86_64::_rdtsc() }
}

// Counts TSC ticks over 10ms of PIT channel 2, gated through port 0x61
fn calibrate() -> u64 {
	unsafe {
		let gate = inb(0x61);
		outb(0x61, (gate & 0xfd) | 1);
		// channel 2, low then high byte, mode 0
		outb(0x43, 0xb0);
		let count: u16 = 11932; // 1193182 Hz / 100
		outb(0x42, count as u8);
		outb(0x42, (count >> 8) as u8);
		// restart the count
		let g = inb(0x61);
		outb(0x61, g & 0xfe);
		outb(0x61, g | 1);
		let t0 = rdtsc();
		while inb(0x61) & 0x20 == 0 {}
		(rdtsc() - t0) * 100
	}
}

fn cmos(reg: u8) -> u8 {
	unsafe {
		outb(0x70, reg);
		inb(0x71)
	}
}

// Seconds since 1970 from the CMOS clock, which keeps UTC in QEMU
fn rtc() -> u64 {
	// wait out an update, so the fields agree
	while cmos(0x0a) & 0x80 != 0 {}
	let b = cmos(0x0b);
	let bcd = |v: u8| if b & 4 == 0 { (v & 15) + (v >> 4) * 10 } else { v };
	let (s, m) = (bcd(cmos(0)) as u64, bcd(cmos(2)) as u64);
	let hr = cmos(4);
	let mut h = bcd(hr & 0x7f) as u64;
	if b & 2 == 0 && hr & 0x80 != 0 {
		h = (h + 12) % 24;
	}
	let (d, mo, y) = (bcd(cmos(7)) as i64, bcd(cmos(8)) as i64, 2000 + bcd(cmos(9)) as i64);
	// days from civil, Howard Hinnant's method
	let y = if mo <= 2 { y - 1 } else { y };
	let era = y.div_euclid(400);
	let yoe = y - era * 400;
	let doy = (153 * (if mo > 2 { mo - 3 } else { mo + 9 }) + 2) / 5 + d - 1;
	let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	let days = era * 146097 + doe - 719468;
	days as u64 * 86400 + h * 3600 + m * 60 + s
}

pub fn init() {
	unsafe {
		TSC_HZ = calibrate();
		UNIX0 = rtc();
		TSC0 = rdtsc();
	}
}

pub fn hz() -> u64 {
	unsafe { TSC_HZ }
}

// Nanoseconds since boot
pub fn mono_ns() -> u64 {
	// another core's count can be a little behind
	let t = rdtsc().saturating_sub(unsafe { TSC0 });
	(t as u128 * 1_000_000_000 / hz() as u128) as u64
}

pub fn unix_ns() -> u64 {
	(unsafe { UNIX0 }) * 1_000_000_000 + mono_ns()
}
