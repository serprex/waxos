// COM1, polled: interrupts stay off. Output turns \n into \r\n.
// Input is cooked a line at a time like a terminal: echo, backspace, ^U, & ^D for end of file
use core::arch::asm;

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

// The line being typed or handed out, & whether it's done. eof is a ^D on an empty line
pub struct Tty {
	line: [u8; 4096],
	len: usize,
	pos: usize,
	ready: bool,
	eof: bool,
}

pub static mut TTY: Tty = Tty { line: [0; 4096], len: 0, pos: 0, ready: false, eof: false };

impl Tty {
	// Takes in what's been typed. True once there's a line (or end of file) to read
	pub fn poll(&mut self) -> bool {
		while !self.ready {
			let Some(b) = getb() else { return false };
			match b {
				b'\r' | b'\n' => {
					write(b"\n");
					self.line[self.len] = b'\n';
					self.len += 1;
					self.ready = true;
				}
				// ^D: end of file on an empty line, else hand out what's there
				4 => {
					self.eof = self.len == 0;
					self.ready = true;
				}
				0x7f | 8 => {
					if self.len > 0 {
						self.len -= 1;
						write(b"\x08 \x08");
					}
				}
				// ^U clears the line
				0x15 => {
					while self.len > 0 {
						self.len -= 1;
						write(b"\x08 \x08");
					}
				}
				b if b >= 0x20 || b == b'\t' => {
					if self.len < self.line.len() - 1 {
						self.line[self.len] = b;
						self.len += 1;
						putb(b);
					}
				}
				_ => {}
			}
		}
		true
	}

	// Reads up to buf.len() bytes of the current line, waiting for one if needed. 0 is end of file
	pub fn read(&mut self, buf: &mut [u8]) -> usize {
		while !self.poll() {
			core::hint::spin_loop();
		}
		let n = buf.len().min(self.len - self.pos);
		buf[..n].copy_from_slice(&self.line[self.pos..self.pos + n]);
		self.pos += n;
		if self.pos == self.len || self.eof {
			self.ready = false;
			self.eof = false;
			self.len = 0;
			self.pos = 0;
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
