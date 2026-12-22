// COM1, polled: interrupts stay off. Output turns \n into \r\n.
// Input is cooked a line at a time like a terminal: echo, backspace, ^U, ^D for end of file, & ^C, ^\ & ^Z for signals.
// A program can turn each of those off, to get each key as it's typed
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
	// ^C, ^\ or ^Z was typed: the signal's number
	pub signal: Option<usize>,
	// what's on, as termios's c_lflag has it: ISIG, ICANON & ECHO
	pub modes: u32,
}

pub const ISIG: u32 = 1;
pub const ICANON: u32 = 2;
pub const ECHO: u32 = 8;

pub static mut TTY: Tty = Tty { line: Vec::new(), done: VecDeque::new(), signal: None, modes: ISIG | ICANON | ECHO };

impl Tty {
	// Changes what's on. A line that was being typed can be read without its end
	pub fn set(&mut self, modes: u32) {
		if self.modes & !modes & ICANON != 0 && !self.line.is_empty() {
			self.done.push_back(take(&mut self.line));
		}
		self.modes = modes & (ISIG | ICANON | ECHO);
	}

	fn echo(&self, b: &[u8]) {
		if self.modes & ECHO != 0 {
			write(b);
		}
	}

	// Takes in what's been typed. True once there's a line (or end of file) to read
	pub fn poll(&mut self) -> bool {
		while self.done.iter().map(Vec::len).sum::<usize>() < AHEAD {
			let Some(b) = getb() else { break };
			match b {
				// these drop all that wasn't read
				3 | 0x1c | 0x1a if self.modes & ISIG != 0 => {
					self.echo(match b { 3 => b"^C", 0x1a => b"^Z", _ => b"^\\" });
					self.line.clear();
					self.done.clear();
					self.signal = Some(match b { 3 => 2, 0x1a => 20, _ => 3 });
				}
				b if self.modes & ICANON == 0 => {
					let b = if b == b'\r' { b'\n' } else { b };
					self.echo(&[b]);
					self.done.push_back(alloc::vec![b]);
				}
				b'\r' | b'\n' => {
					self.echo(b"\n");
					self.line.push(b'\n');
					self.done.push_back(take(&mut self.line));
				}
				// ^D hands out what's there, which is nothing on an empty line
				4 => self.done.push_back(take(&mut self.line)),
				0x7f | 8 => {
					if self.line.pop().is_some() {
						self.echo(b"\x08 \x08");
					}
				}
				// ^U clears the line
				0x15 => {
					while self.line.pop().is_some() {
						self.echo(b"\x08 \x08");
					}
				}
				b if b >= 0x20 || b == b'\t' => {
					if self.line.len() < AHEAD - 1 {
						self.line.push(b);
						self.echo(&[b]);
					}
				}
				_ => {}
			}
		}
		!self.done.is_empty()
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
