// COM1, polled: interrupts stay off. Output turns \n into \r\n.
// Input is cooked a line at a time like a terminal: echo, backspace, ^U, ^D for end of file, & ^C, ^\ & ^Z for signals.
// A program can turn each of those off, to get each key as it's typed, or choose other keys. ^S & ^Q do nothing
use crate::time;
use alloc::collections::VecDeque;
use alloc::vec::Vec;
use core::arch::asm;
use core::mem::take;

const COM1: u16 = 0x3f8;

pub unsafe fn outb(port: u16, v: u8) {
	unsafe { asm!("out dx, al", in("dx") port, in("al") v, options(nomem, nostack)) };
}

pub unsafe fn inb(port: u16) -> u8 {
	let v: u8;
	unsafe { asm!("in al, dx", out("al") v, in("dx") port, options(nomem, nostack)) };
	v
}

pub fn init() {
	unsafe {
		outb(COM1 + 1, 0); // no interrupts
		outb(COM1 + 3, 0x80); // set the divisor
		outb(COM1, 1); // 115200 baud
		outb(COM1 + 1, 0);
		outb(COM1 + 3, 0x03); // 8 bits, no parity, 1 stop bit
		// FIFOs stay off: turning them on drops bytes typed before boot
		outb(COM1 + 4, 0x03);
	}
}

fn putb(b: u8) {
	unsafe {
		while inb(COM1 + 5) & 0x20 == 0 {}
		outb(COM1, b);
	}
}

pub fn write(bytes: &[u8]) {
	for &b in bytes {
		if b == b'\n' {
			putb(b'\r');
		}
		putb(b);
	}
}

// A typed byte, if there is one
fn getb() -> Option<u8> {
	unsafe { if inb(COM1 + 5) & 1 == 0 { None } else { Some(inb(COM1)) } }
}

// how much typed text waits to be read, before we take no more
const AHEAD: usize = 4096;

pub struct Tty {
	// the line being typed
	line: Vec<u8>,
	// those done but not read yet. An empty one is a ^D, for end of file
	done: VecDeque<Vec<u8>>,
	// ^C, ^\ or ^Z was typed, or the size changed: the signal's number
	pub signal: Option<usize>,
	// what's on, as termios's c_lflag has it: ISIG, ICANON, ECHO & TOSTOP, which only waxhost looks at
	pub modes: u32,
	// termios's c_cc, where 0 is off
	pub chars: [u8; 12],
	// when a key was last typed
	last: u64,
	// what a program said it is: rows, columns & 2 that no one uses
	pub size: [u16; 4],
}

const ISIG: u32 = 1;
const ICANON: u32 = 2;
const ECHO: u32 = 8;
const TOSTOP: u32 = 0x100;

// places in chars
const INTR: usize = 0;
const QUIT: usize = 1;
const ERASE: usize = 2;
const KILL: usize = 3;
const EOF: usize = 4;
const TIME: usize = 5;
const MIN: usize = 6;
const START: usize = 8;
const STOP: usize = 9;
const SUSP: usize = 10;
const EOL: usize = 11;

pub static mut TTY: Tty = Tty {
	line: Vec::new(),
	done: VecDeque::new(),
	signal: None,
	modes: ISIG | ICANON | ECHO,
	chars: [3, 0x1c, 0x7f, 0x15, 4, 0, 1, 0, 0x11, 0x13, 0x1a, 0],
	last: 0,
	size: [0; 4],
};

// whether b is shown as ^ & a letter
fn caret(b: u8) -> bool {
	b == 0x7f || b < 0x20 && b != b'\t' && b != b'\n'
}

impl Tty {
	// Changes what's on. A line that was being typed can be read without its end
	pub fn set(&mut self, modes: u32, chars: [u8; 12]) {
		if self.modes & !modes & ICANON != 0 {
			self.done.push_back(take(&mut self.line));
			self.done.retain(|l| !l.is_empty());
		}
		self.modes = modes & (ISIG | ICANON | ECHO | TOSTOP);
		self.chars = chars;
	}

	pub fn resize(&mut self, to: [u16; 4]) {
		if self.size != to {
			self.size = to;
			self.signal.get_or_insert(28);
		}
	}

	fn echo(&self, b: u8) {
		if self.modes & ECHO != 0 {
			if caret(b) {
				write(&[b'^', b ^ 0x40]);
			} else {
				write(&[b]);
			}
		}
	}

	// Takes back the last byte of the line. False when there's none
	fn erase(&mut self) -> bool {
		let Some(b) = self.line.pop() else { return false };
		if self.modes & ECHO != 0 {
			write(if caret(b) { b"\x08\x08  \x08\x08" } else { b"\x08 \x08" });
		}
		true
	}

	// how many bytes can be read
	fn have(&self) -> usize {
		self.done.iter().map(Vec::len).sum()
	}

	// Takes in what's been typed
	fn fill(&mut self) {
		while self.have() < AHEAD {
			let Some(b) = getb() else { break };
			let b = if b == b'\r' { b'\n' } else { b };
			let chars = self.chars;
			let is = |i: usize| b != 0 && chars[i] == b;
			let signal = [(INTR, 2), (QUIT, 3), (SUSP, 20)].into_iter().find(|s| is(s.0));
			if self.modes & ISIG != 0 && let Some((_, n)) = signal {
				// these drop all that wasn't read
				self.echo(b);
				self.line.clear();
				self.done.clear();
				self.signal = Some(n);
			} else if self.modes & ICANON == 0 {
				self.echo(b);
				self.done.push_back(alloc::vec![b]);
				self.last = time::mono_ns();
			} else if b == b'\n' || is(EOL) {
				self.echo(b);
				self.line.push(b);
				self.done.push_back(take(&mut self.line));
			} else if is(EOF) {
				// hands out what's there, which is nothing on an empty line
				self.done.push_back(take(&mut self.line));
			} else if is(ERASE) || b == 8 && chars[ERASE] == 0x7f {
				self.erase();
			} else if is(KILL) {
				while self.erase() {}
			} else if !is(START) && !is(STOP) && self.line.len() < AHEAD - 1 {
				self.line.push(b);
				self.echo(b);
			}
		}
	}

	// Takes in what's been typed. True once there's something to read: a line or end of file, or keys, as many as MIN
	// says unless there's a TIME
	pub fn poll(&mut self) -> bool {
		self.fill();
		if self.modes & ICANON != 0 {
			return !self.done.is_empty();
		}
		self.have() >= if self.chars[TIME] == 0 { self.chars[MIN].max(1) as usize } else { 1 }
	}

	// Whether a read of up to n bytes that began at time since is done waiting. With no MIN it waits for a key till TIME is
	// up. With one, TIME counts from the last key, once there is one
	pub fn ready(&mut self, n: usize, since: u64) -> bool {
		self.fill();
		if self.modes & ICANON != 0 {
			return !self.done.is_empty();
		}
		let (have, min, wait) = (self.have(), self.chars[MIN] as usize, self.chars[TIME] as u64 * 100_000_000);
		if have >= min.min(n).max(1) || min == 0 && wait == 0 {
			return true;
		}
		let from = if min == 0 { since } else { since.max(self.last) };
		wait > 0 && (min == 0 || have > 0) && time::mono_ns() >= from + wait
	}

	// Reads up to buf.len() bytes of the first line that's done, or of all keys typed. 0 is end of file, or that
	// there's none: callers wait for poll to say there is
	pub fn read(&mut self, buf: &mut [u8]) -> usize {
		let mut n = self.next(buf);
		while self.modes & ICANON == 0 && n > 0 && n < buf.len() && !self.done.is_empty() {
			n += self.next(&mut buf[n..]);
		}
		n
	}

	fn next(&mut self, buf: &mut [u8]) -> usize {
		let Some(l) = self.done.front_mut() else { return 0 };
		let n = buf.len().min(l.len());
		buf[..n].copy_from_slice(&l[..n]);
		l.drain(..n);
		if l.is_empty() {
			self.done.pop_front();
		}
		n
	}
}

pub struct Out;
impl core::fmt::Write for Out {
	fn write_str(&mut self, s: &str) -> core::fmt::Result {
		write(s.as_bytes());
		Ok(())
	}
}

#[macro_export]
macro_rules! kprintln {
	($($t:tt)*) => {{
		use core::fmt::Write;
		let _ = writeln!($crate::serial::Out, $($t)*);
	}};
}
