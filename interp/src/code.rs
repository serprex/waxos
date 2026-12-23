// What wasm is compiled to: 64 bit words, each an op & three slots, a, b & c, of 16 bits. Slots are 8 bytes, from where
// the frame starts: first the locals, then the wasm stack, where each value has the place its depth gives it.
// Some ops have a number of 32 bits in place of b & c, & some have more words after them.
// A branch's target is always the top half of a word: how far it is from the start of the module's code.
// a is where a result goes, when there's one

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u16)]
// most are only made by op(), from the first of their group
#[allow(dead_code)]
#[rustfmt::skip]
pub enum Op {
	// compares: a = b ? c. The I ones have an i16 for c. The op next to one, by its lowest bit, is its opposite
	Eq32, Ne32, LtS32, GeS32, LtU32, GeU32,
	Eq32I, Ne32I, LtS32I, GeS32I, LtU32I, GeU32I,
	Eq64, Ne64, LtS64, GeS64, LtU64, GeU64,
	Eq64I, Ne64I, LtS64I, GeS64I, LtU64I, GeU64I,
	// the same in the same order, as branches: a ? b, with the target in the next word
	BrEq32, BrNe32, BrLtS32, BrGeS32, BrLtU32, BrGeU32,
	BrEq32I, BrNe32I, BrLtS32I, BrGeS32I, BrLtU32I, BrGeU32I,
	BrEq64, BrNe64, BrLtS64, BrGeS64, BrLtU64, BrGeU64,
	BrEq64I, BrNe64I, BrLtS64I, BrGeS64I, BrLtU64I, BrGeU64I,
	// if a, & if not
	BrIf, BrIfZ,
	// a = b op c, with an i16 for c in the I ones
	Add32, Mul32, And32, Or32, Xor32, Shl32, ShrS32, ShrU32,
	Add32I, Mul32I, And32I, Or32I, Xor32I, Shl32I, ShrS32I, ShrU32I,
	Add64, Mul64, And64, Or64, Xor64, Shl64, ShrS64, ShrU64,
	Add64I, Mul64I, And64I, Or64I, Xor64I, Shl64I, ShrS64I, ShrU64I,
	Sub32, DivS32, DivU32, RemS32, RemU32,
	Sub64, DivS64, DivU64, RemS64, RemU64,
	AddF, SubF, MulF, DivF, EqF, NeF, LtF, LeF,
	ExtS, ExtU,
	// the rest of the number ops. c, or the next word, is wasm's opcode
	Un, Bin,
	Copy, Copy2, Const32, Const64, Const128,
	// a = next word's low 16 bits ? b : c
	Select, Select2,
	// each function starts with it: a is how many slots its params have, b the locals too, c the whole frame
	Enter,
	Unreachable, Br,
	// a picks one of the words after it, which are targets. Their count is on top
	BrTable,
	// a is where the args are, & then the results. Call has a target, CallI a func's number.
	// CallRef has a slot in b, & so has CallInd, with a table & a type in the next word
	Call, CallI, CallRef, CallInd,
	Tail, TailI, TailRef, TailInd,
	Ret1,
	// b slots from a
	RetN,
	// a global of this instance's own, by its place there, or any by its number
	GGet, GSet, GGetI, GSetI,
	// a global of 16 bytes. c is 0 to get it, 1 to set it. The next word has its number
	G128,
	// a = [b + c], & [a + c] = b. The Far ones have the offset in the next word
	L8U, L8S, L8S64, L16U, L16S, L16S64, L32, L32S64, L64, L128, S8, S16, S32, S64, S128,
	L8UFar, L8SFar, L8S64Far, L16UFar, L16SFar, L16S64Far, L32Far, L32S64Far, L64Far, L128Far, S8Far, S16Far, S32Far, S64Far, S128Far,
	// the one of those that c says, with any memory. Next word: the offset. Next: the memory, & 1 on top when addresses are i64
	MemX,
	MemSize,
	// a = grow memory c by b
	MemGrow,
	// args from a on, where the ref goes too. The type is on top
	StructNew, StructZero,
	// a = b.[c], where c is an offset in units of the field's size, or of 8 for G128
	G8U, G8S, G16U, G16S, G32, G64, G128S,
	// a.[c] = b
	P8, P16, P32, P64, P128,
	// a = b[c]
	A8U, A8S, A16U, A16S, A32, A64, A128,
	// a[b] = c
	W8, W16, W32, W64, W128,
	ALen,
	// a is a ref, b is whether null is fine. The type is in the next word, as heap_code gives it
	Cast,
	// a = whether b is one. c is whether null is. The type is in the next word
	Test,
	// a is a ref, b has 1 when null is one & 2 when the branch is for those that aren't. Next word: the type, & the target on top
	BrCast,
	NonNull,
	I31New, I31S, I31U,
	RefFunc,
	// a = table c [b], & table c [a] = b
	TGet, TSet,
	// table b, args from a on
	TGrow,
	Throw, ThrowRef,
	// a = op(b, c, d). Next word: the op, d's slot, & a lane
	Simd,
	// next 2 words: the lanes
	Shuffle,
	// a vector load or store. b is the address, c the vector. Next words: as MemX, with the op & the lane in the last one too
	SimdMem,
	// args from a on. b is one of Misc. Next word: two numbers it takes
	Misc,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u16)]
// most are only made by op(), from the first of their group
#[allow(dead_code)]
pub enum Misc {
	MemInit,
	DataDrop,
	MemCopy,
	MemFill,
	TableInit,
	ElemDrop,
	TableCopy,
	TableSize,
	TableFill,
	ArrayNew,
	ArrayZero,
	ArrayFixed,
	ArrayData,
	ArrayElem,
	ArrayFill,
	ArrayCopy,
	ArrayInitData,
	ArrayInitElem,
}

pub fn word(op: Op, a: u16, b: u16, c: u16) -> u64 {
	op as u64 | (a as u64) << 16 | (b as u64) << 32 | (c as u64) << 48
}

// one with a number on top
pub fn word32(op: Op, a: u16, n: u32) -> u64 {
	op as u64 | (a as u64) << 16 | (n as u64) << 32
}

// The op n after the first
pub fn op(first: Op, n: u16) -> Op {
	// SAFETY: callers stay within a group of ops
	unsafe { core::mem::transmute(first as u16 + n) }
}

// What code has for a heap type. Those with a number are types
use crate::types::Heap;
const ABS: u32 = 0xffff_ff00;
const ALL: [Heap; 12] = [
	Heap::Any,
	Heap::Eq,
	Heap::I31,
	Heap::Struct,
	Heap::Array,
	Heap::None,
	Heap::Func,
	Heap::NoFunc,
	Heap::Extern,
	Heap::NoExtern,
	Heap::Exn,
	Heap::NoExn,
];
pub fn heap_code(h: Heap) -> u32 {
	match h {
		Heap::Type(t) => t,
		h => ABS | ALL.iter().position(|a| *a == h).unwrap_or(5) as u32,
	}
}
pub fn code_heap(c: u32) -> Heap {
	if c < ABS { Heap::Type(c) } else { ALL[(c & 0xff) as usize] }
}

// Where an exception goes from code between from & to
pub struct Handler {
	pub from: u32,
	pub to: u32,
	pub catches: alloc::vec::Vec<Catch>,
}

pub struct Catch {
	// none for all
	pub tag: Option<u32>,
	// whether the exception itself goes after what it holds
	pub exn: bool,
	pub target: u32,
	pub slot: u32,
}
