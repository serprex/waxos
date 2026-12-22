// Threads. waxhost makes them with clone, as musl's pthread_create does; they share all memory & files.
// One CPU for now: a thread runs until it waits (futex, sleep, console input), yields,
// or the timer interrupts it (see cpu.rs), which happens only while the program runs, never in the kernel.
// Each thread has its own kernel stack. A switched out thread's registers are saved on it:
// what the program had at its syscall (see sys.rs), then the kernel's own below
use crate::{kprintln, mem, sys, time};
use alloc::boxed::Box;
use alloc::vec::Vec;
use core::arch::{asm, global_asm};

const KSTACK: usize = 256 << 10;
const MSR_FS_BASE: u32 = 0xc000_0100;
const MSR_GS_BASE: u32 = 0xc000_0101;

const EAGAIN: isize = 11;
const EINVAL: isize = 22;
const ENOMEM: isize = 12;
const ENOSYS: isize = 38;
const ETIMEDOUT: isize = 110;

// What the syscall & timer stubs read through gs: one per CPU
#[repr(C)]
pub struct Cpu {
	kstack_top: usize,
	user_rsp: usize,
	// 1 while the CPU halts in cpu::idle
	idle: usize,
}

static mut CPU0: Cpu = Cpu { kstack_top: 0, user_rsp: 0, idle: 0 };

// The FPU & SSE registers, as fxsave stores them
#[repr(C, align(16))]
#[derive(Clone)]
struct Fx([u8; 512]);

#[derive(PartialEq)]
enum State {
	Run,
	// waiting on a futex at this address
	Futex(usize),
	Sleep,
	Dead,
}

struct Thread {
	tid: usize,
	// the kernel stack's start & where it was when switched out
	kstack: usize,
	ksp: usize,
	fs: u64,
	fx: Box<Fx>,
	state: State,
	// when a wait ends, in mono_ns; u64::MAX for never
	until: u64,
	timed_out: bool,
	// set to 0 & woken when the thread ends, for pthread_join
	clear_tid: usize,
	// CPU time used so far in ns: the program's & the kernel's for it. mark is when it was last added to
	user: u64,
	sys: u64,
	mark: u64,
}

struct Sched {
	threads: Vec<Thread>,
	cur: usize,
	next_tid: usize,
}

static mut SCHED: Option<Sched> = None;

#[allow(static_mut_refs)]
fn sched() -> &'static mut Sched {
	// SAFETY: one CPU & no interrupts; callers don't hold this across a switch
	unsafe { SCHED.as_mut().unwrap() }
}

global_asm!(
	r#"
.section .text
// ctx_switch(save: *mut usize, to: usize): saves the kernel's registers on this stack & its place
// in *save, then picks up the other thread where it left off
.global ctx_switch
ctx_switch:
	push %rbp
	push %rbx
	push %r12
	push %r13
	push %r14
	push %r15
	mov %rsp, (%rdi)
	mov %rsi, %rsp
	pop %r15
	pop %r14
	pop %r13
	pop %r12
	pop %rbx
	pop %rbp
	ret
"#,
	options(att_syntax)
);

// The timer interrupt, on the TSS's interrupt stack. It moves what the CPU pushed to the
// thread's kernel stack, unused while the program runs, saves the registers there, & lets
// preempt() switch threads. When this thread is picked again it carries on from there.
// cld as the program may be in a backwards copy, which would make the kernel's copies go backwards
// too; iretq puts its flags back
global_asm!(
	r#"
.section .text
.global timer_entry
timer_entry:
	# halted in the kernel: only wake it
	cmpq $0, %gs:16
	jne timer_idle
	cld
	push %rax
	push %rbx
	mov %gs:0, %rax
	mov 48(%rsp), %rbx
	mov %rbx, -8(%rax)
	mov 40(%rsp), %rbx
	mov %rbx, -16(%rax)
	mov 32(%rsp), %rbx
	mov %rbx, -24(%rax)
	mov 24(%rsp), %rbx
	mov %rbx, -32(%rax)
	mov 16(%rsp), %rbx
	mov %rbx, -40(%rax)
	mov 8(%rsp), %rbx
	mov %rbx, -48(%rax)
	mov (%rsp), %rbx
	lea -48(%rax), %rsp
	pop %rax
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
	call preempt
	pop %r15
	pop %r14
	pop %r13
	pop %r12
	pop %r11
	pop %r10
	pop %r9
	pop %r8
	pop %rbp
	pop %rdi
	pop %rsi
	pop %rdx
	pop %rcx
	pop %rbx
	pop %rax
	iretq
timer_idle:
	push %rax
	# the local APIC's EOI
	mov $0xfee000b0, %eax
	movl $0, (%rax)
	pop %rax
	iretq
"#,
	options(att_syntax)
);

#[unsafe(no_mangle)]
extern "C" fn preempt() {
	crate::cpu::eoi();
	charge(true);
	yield_now();
}

unsafe extern "C" {
	fn timer_entry();
	fn ctx_switch(save: *mut usize, to: usize);
	// in sys.rs: a new thread starts here, returning 0 from clone
	fn sys_child();
}

unsafe fn fxsave(fx: &mut Fx) {
	unsafe { asm!("fxsave64 [{}]", in(reg) fx.0.as_mut_ptr()) };
}

unsafe fn fxrstor(fx: &Fx) {
	unsafe { asm!("fxrstor64 [{}]", in(reg) fx.0.as_ptr()) };
}

pub fn init() {
	let kstack = mem::alloc(KSTACK).expect("no memory for a kernel stack");
	unsafe {
		CPU0.kstack_top = kstack + KSTACK;
		sys::wrmsr(MSR_GS_BASE, &raw const CPU0 as u64);
		SCHED = Some(Sched {
			threads: alloc::vec![Thread {
				tid: 1,
				kstack,
				ksp: 0,
				fs: 0,
				fx: Box::new(Fx([0; 512])),
				state: State::Run,
				until: u64::MAX,
				timed_out: false,
				clear_tid: 0,
				user: 0,
				sys: 0,
				mark: time::mono_ns(),
			}],
			cur: 0,
			next_tid: 2,
		});
	}
	crate::cpu::init(timer_entry as *const () as u64);
}

pub fn tid() -> usize {
	let s = sched();
	s.threads[s.cur].tid
}

// Adds the time since mark to the running thread's: to user when the kernel is entered, else to sys
pub fn charge(user: bool) {
	let s = sched();
	let t = &mut s.threads[s.cur];
	let now = time::mono_ns();
	let d = now.saturating_sub(t.mark);
	if user { t.user += d } else { t.sys += d }
	t.mark = now;
}

// Lets another thread run, if one can
pub fn yield_now() {
	schedule();
}

// Lets others run, & comes back in 10 ms. For waiting on what nothing wakes us for
pub fn nap() {
	let _ = wait(State::Sleep, time::mono_ns() + 10_000_000);
}

// Runs the next thread that can run, round robin, & comes back when this one is picked again.
// The current thread's state says whether it can be: set it before calling
fn schedule() {
	charge(false);
	let s = sched();
	let n = s.threads.len();
	let next = loop {
		let now = time::mono_ns();
		let mut soonest = u64::MAX;
		for t in s.threads.iter_mut() {
			if matches!(t.state, State::Futex(_) | State::Sleep) {
				if t.until <= now {
					t.state = State::Run;
					t.timed_out = true;
				} else {
					soonest = soonest.min(t.until);
				}
			}
		}
		if let Some(i) = (1..=n).map(|k| (s.cur + k) % n).find(|&i| s.threads[i].state == State::Run) {
			break i;
		}
		if soonest == u64::MAX {
			kprintln!("waxos: every thread is waiting & none can wake");
			crate::exit(1);
		}
		// nothing to run until a timer is up: wait for it
		crate::cpu::idle(soonest - now);
	};
	// time spent waiting above is no one's
	s.threads[next].mark = time::mono_ns();
	if next != s.cur {
		switch(next);
	}
	reap();
}

fn switch(next: usize) {
	let s = sched();
	let prev = s.cur;
	unsafe {
		let (p, q): (*mut Thread, *mut Thread) = (&raw mut s.threads[prev], &raw mut s.threads[next]);
		fxsave(&mut (*p).fx);
		(*p).fs = sys::rdmsr(MSR_FS_BASE);
		sys::wrmsr(MSR_FS_BASE, (*q).fs);
		fxrstor(&(*q).fx);
		CPU0.kstack_top = (*q).kstack + KSTACK;
		s.cur = next;
		// ksp is written as we leave, so a list that moves later doesn't matter
		ctx_switch(&raw mut (*p).ksp, (*q).ksp);
	}
}

// Frees the stacks of threads that ended, apart from the one we're on
fn reap() {
	let s = sched();
	let cur_tid = s.threads[s.cur].tid;
	let mut i = 0;
	while i < s.threads.len() {
		if s.threads[i].state == State::Dead && s.threads[i].tid != cur_tid {
			let t = s.threads.remove(i);
			mem::free(t.kstack, t.kstack + KSTACK);
		} else {
			i += 1;
		}
	}
	s.cur = s.threads.iter().position(|t| t.tid == cur_tid).unwrap();
}

unsafe fn put<T>(p: usize, v: T) {
	unsafe { (p as *mut T).write_unaligned(v) };
}

unsafe fn get<T>(p: usize) -> T {
	unsafe { (p as *const T).read_unaligned() }
}

// A timespec at p as nanoseconds
unsafe fn ts(p: usize) -> u64 {
	let [s, ns]: [u64; 2] = unsafe { get(p) };
	s.saturating_mul(1_000_000_000).saturating_add(ns)
}

fn wake(addr: usize, n: usize) -> usize {
	let mut woke = 0;
	for t in sched().threads.iter_mut() {
		if woke == n {
			break;
		}
		if t.state == State::Futex(addr) {
			t.state = State::Run;
			t.timed_out = false;
			woke += 1;
		}
	}
	woke
}

// Waits on the current thread until woken or the time (mono_ns) is up
fn wait(state: State, until: u64) -> Result<usize, isize> {
	let s = sched();
	let t = &mut s.threads[s.cur];
	t.state = state;
	t.until = until;
	t.timed_out = false;
	schedule();
	let s = sched();
	if s.threads[s.cur].timed_out { Err(ETIMEDOUT) } else { Ok(0) }
}

// The thread syscalls. None for the others, which sys.rs answers.
// regs is the program's registers at the syscall, as the stub saved them
pub unsafe fn call(nr: usize, a: [usize; 6], regs: *const usize) -> Option<Result<usize, isize>> {
	unsafe {
		Some(match nr {
			56 => clone(a, regs),
			// exit ends this thread; the last one to end powers off
			60 => {
				let s = sched();
				if s.threads.iter().filter(|t| t.state != State::Dead).count() == 1 {
					crate::exit(a[0] as i32);
				}
				let t = &mut s.threads[s.cur];
				let ct = t.clear_tid;
				t.state = State::Dead;
				if ct != 0 {
					put(ct, 0u32);
					wake(ct, 1);
				}
				schedule();
				unreachable!()
			}
			186 => Ok(tid()),
			218 => {
				let s = sched();
				s.threads[s.cur].clear_tid = a[0];
				Ok(tid())
			}
			24 => {
				yield_now();
				Ok(0)
			}
			202 => futex(a),
			// getrusage, for this thread only: user & system time as seconds & us, then 14 counts left 0
			98 => {
				if a[0] != 1 {
					return Some(Err(EINVAL));
				}
				charge(false);
				let s = sched();
				let t = &s.threads[s.cur];
				let mut r = [0u64; 18];
				for (i, ns) in [t.user, t.sys].into_iter().enumerate() {
					r[i * 2] = ns / 1_000_000_000;
					r[i * 2 + 1] = ns % 1_000_000_000 / 1000;
				}
				put(a[1], r);
				Ok(0)
			}
			// nanosleep, clock_nanosleep
			35 => wait(State::Sleep, time::mono_ns().saturating_add(ts(a[0]))).or(Ok(0)),
			230 => {
				let t = ts(a[2]);
				let until = if a[1] & 1 == 0 {
					time::mono_ns().saturating_add(t)
				} else if a[0] == 0 {
					t.saturating_sub(time::unix_ns() - time::mono_ns())
				} else {
					t
				};
				wait(State::Sleep, until).or(Ok(0))
			}
			_ => return None,
		})
	}
}

unsafe fn futex(a: [usize; 6]) -> Result<usize, isize> {
	const CLOCK_REALTIME: usize = 256;
	let addr = a[0];
	unsafe {
		match a[1] & 0x7f {
			// wait: a[3] is a time from now. wait_bitset: a[3] is a time on the clock
			0 | 9 => {
				if get::<u32>(addr) != a[2] as u32 {
					return Err(EAGAIN);
				}
				let until = match (a[3], a[1] & 0x7f) {
					(0, _) => u64::MAX,
					(p, 0) => time::mono_ns().saturating_add(ts(p)),
					(p, _) if a[1] & CLOCK_REALTIME != 0 => ts(p).saturating_sub(time::unix_ns() - time::mono_ns()),
					(p, _) => ts(p),
				};
				wait(State::Futex(addr), until)
			}
			1 | 10 => Ok(wake(addr, a[2])),
			// requeue & cmp_requeue: wake a[2], move up to a[3] more to wait on a[4]
			3 | 4 => {
				if a[1] & 0x7f == 4 && get::<u32>(addr) != a[5] as u32 {
					return Err(EAGAIN);
				}
				let woke = wake(addr, a[2]);
				let mut moved = 0;
				for t in sched().threads.iter_mut() {
					if moved < a[3] && t.state == State::Futex(addr) {
						t.state = State::Futex(a[4]);
						moved += 1;
					}
				}
				Ok(woke + moved)
			}
			_ => Err(ENOSYS),
		}
	}
}

unsafe fn clone(a: [usize; 6], regs: *const usize) -> Result<usize, isize> {
	const CLONE_VM: usize = 0x100;
	const CLONE_SETTLS: usize = 0x80000;
	const CLONE_PARENT_SETTID: usize = 0x100000;
	const CLONE_CHILD_CLEARTID: usize = 0x200000;
	const CLONE_CHILD_SETTID: usize = 0x1000000;
	let flags = a[0];
	// threads only: there's one address space, so no fork
	if flags & CLONE_VM == 0 || a[1] == 0 {
		return Err(ENOSYS);
	}
	if flags & 0xff != 0 && flags & 0xff != 17 {
		return Err(EINVAL);
	}
	let kstack = mem::alloc(KSTACK).ok_or(ENOMEM)?;
	let s = sched();
	let tid = s.next_tid;
	s.next_tid += 1;
	unsafe {
		// the program's registers as the parent's, but clone gives 0 & the stack is the new one
		let top = kstack + KSTACK;
		let frame = top - sys::FRAME * 8;
		core::ptr::copy_nonoverlapping(regs, frame as *mut usize, sys::FRAME);
		put(frame, 0usize);
		put(frame + (sys::FRAME - 1) * 8, a[1]);
		// below it, what ctx_switch pops: 6 registers, then where to go
		let ksp = frame - 7 * 8;
		core::ptr::write_bytes(ksp as *mut u8, 0, 6 * 8);
		put(ksp + 6 * 8, sys_child as *const () as usize);
		let mut fx = Box::new(Fx([0; 512]));
		fxsave(&mut fx);
		let fs = if flags & CLONE_SETTLS != 0 { a[4] as u64 } else { sys::rdmsr(MSR_FS_BASE) };
		if flags & CLONE_PARENT_SETTID != 0 {
			put(a[2], tid as u32);
		}
		if flags & CLONE_CHILD_SETTID != 0 {
			put(a[3], tid as u32);
		}
		s.threads.push(Thread {
			tid,
			kstack,
			ksp,
			fs,
			fx,
			state: State::Run,
			until: u64::MAX,
			timed_out: false,
			clear_tid: if flags & CLONE_CHILD_CLEARTID != 0 { a[3] } else { 0 },
			user: 0,
			sys: 0,
			mark: 0,
		});
	}
	Ok(tid)
}
