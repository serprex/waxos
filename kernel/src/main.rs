// waxos: a kernel that runs wasm in ring 0.
// It boots by PVH, fills a file system in memory from the initrd, & runs /waxhost in ring 0.
// waxhost is a static Linux program with a wasm interpreter; this answers its syscalls (sys.rs).
// The kernel command line (QEMU's -append): "strace" logs each syscall,
// & words after "--" are waxhost's args, so "-- wawk 'BEGIN { print 1 }'" runs that & powers off
#![no_std]
#![no_main]

extern crate alloc;

mod boot;
mod cores;
mod cpu;
mod data;
mod fs;
mod idt;
mod image;
mod mem;
mod serial;
mod sys;
mod task;
mod time;

use alloc::string::String;
use alloc::vec::Vec;

// Xen's PVH start info, version 1
#[repr(C)]
struct StartInfo {
	magic: u32,
	version: u32,
	flags: u32,
	nr_modules: u32,
	modlist_paddr: u64,
	cmdline_paddr: u64,
	rsdp_paddr: u64,
	memmap_paddr: u64,
	memmap_entries: u32,
	reserved: u32,
}

#[repr(C)]
struct MemEntry {
	addr: u64,
	size: u64,
	ty: u32,
	reserved: u32,
}

#[repr(C)]
struct ModEntry {
	paddr: u64,
	size: u64,
	cmdline_paddr: u64,
	reserved: u64,
}

unsafe extern "C" {
	static __kernel_end: u8;
}

// Powers off QEMU through its isa-debug-exit device, which exits with (code << 1) | 1.
// Elsewhere it stops the CPU
pub fn exit(code: i32) -> ! {
	unsafe { serial::outb(0xf4, code as u8) };
	loop {
		unsafe { core::arch::asm!("cli; hlt") };
	}
}

#[panic_handler]
fn panic(info: &core::panic::PanicInfo) -> ! {
	cores::stop_others();
	kprintln!("\nwaxos: kernel panic: {info}");
	exit(4)
}

// Words split on spaces, with '..' quoting
fn words(s: &str) -> Vec<String> {
	let mut out = Vec::new();
	let mut cur = String::new();
	let (mut inword, mut quoted) = (false, false);
	for c in s.chars() {
		match c {
			'\'' => {
				quoted = !quoted;
				inword = true;
			}
			' ' if !quoted => {
				if inword {
					out.push(core::mem::take(&mut cur));
				}
				inword = false;
			}
			c => {
				cur.push(c);
				inword = true;
			}
		}
	}
	if inword {
		out.push(cur);
	}
	out
}

#[unsafe(no_mangle)]
extern "C" fn kmain(info: u32) -> ! {
	serial::init();
	idt::init();
	let si = unsafe { &*(info as usize as *const StartInfo) };
	if si.magic != 0x336ec578 {
		panic!("not booted by PVH");
	}
	// free memory is RAM from 1 MiB, less the kernel & what QEMU put there
	let map = unsafe { core::slice::from_raw_parts(si.memmap_paddr as *const MemEntry, si.memmap_entries as usize) };
	for e in map.iter().filter(|e| e.ty == 1) {
		let start = (e.addr as usize).max(1 << 20);
		let end = ((e.addr + e.size) as usize).min(mem::MAPPED);
		if start < end {
			mem::free(start, end);
		}
	}
	let kend = unsafe { &__kernel_end as *const u8 as usize };
	mem::reserve(0, kend);
	mem::reserve(info as usize, info as usize + size_of::<StartInfo>());
	mods_reserve(si);
	let cmdline = if si.cmdline_paddr != 0 {
		mem::reserve(si.cmdline_paddr as usize, si.cmdline_paddr as usize + 4096);
		unsafe { core::ffi::CStr::from_ptr(si.cmdline_paddr as *const ::core::ffi::c_char) }.to_str().unwrap_or("")
	} else {
		""
	};
	mem::init_heap(64 << 20);
	time::init();
	kprintln!("waxos: {} MiB free, TSC {} MHz", mem::free_bytes() >> 20, time::hz() / 1_000_000);

	let mut fs = fs::Fs::new();
	let mods = unsafe { core::slice::from_raw_parts(si.modlist_paddr as *const ModEntry, si.nr_modules as usize) };
	for m in mods {
		let tar = unsafe { core::slice::from_raw_parts(m.paddr as *const u8, m.size as usize) };
		fs.load_tar(tar);
		// the files were copied to pages of their own
		mem::free(m.paddr as usize, (m.paddr + m.size) as usize);
	}
	fs.add_devs();
	if mods.is_empty() {
		kprintln!("waxos: no initrd, so there's no /waxhost to run");
	}

	let (opts, args) = match cmdline.find("--") {
		Some(i) => (&cmdline[..i], words(&cmdline[i + 2..])),
		None => (cmdline, Vec::new()),
	};
	sys::init(fs, opts.split(' ').any(|w| w == "strace"));
	task::init();
	cores::start();
	kprintln!("waxos: {} cores", cores::all().len());
	let Some(img) = sys::image(b"/waxhost") else {
		kprintln!("waxos: no /waxhost in the initrd");
		exit(1)
	};
	let mut argv = alloc::vec!["waxhost"];
	argv.extend(args.iter().map(|s| s.as_str()));
	let envp = ["HOME=/", "PATH=/bin", "TERM=vt100", "TMPDIR=/tmp", "LC_ALL=C", "MAIL=/var/mail/root"];
	let Err(e) = image::run(img, &argv, &envp);
	kprintln!("waxos: can't run /waxhost: {e}");
	exit(1)
}

fn mods_reserve(si: &StartInfo) {
	if si.nr_modules == 0 {
		return;
	}
	let list = si.modlist_paddr as usize;
	mem::reserve(list, list + si.nr_modules as usize * size_of::<ModEntry>());
	let mods = unsafe { core::slice::from_raw_parts(list as *const ModEntry, si.nr_modules as usize) };
	for m in mods {
		mem::reserve(m.paddr as usize, (m.paddr + m.size) as usize);
	}
}
