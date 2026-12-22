// Locks on parts of files, as fcntl has them. The system's own would take all commands for one owner, as they share
// waxhost's process, so these are only known here
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};

#[derive(Clone, Copy, PartialEq)]
pub enum Owner {
	Proc(i32),
	// an open file, by its address
	Open(usize),
}

// a file's dev & ino
pub type Id = (u64, u64);

#[derive(Clone, Copy)]
pub struct Lock {
	pub file: Id,
	pub by: Owner,
	pub write: bool,
	pub from: u64,
	// the first byte past it
	pub to: u64,
}

static LOCKS: Mutex<Vec<Lock>> = Mutex::new(Vec::new());
// the lock each program that waits for one wants, by its pid. LOCKS is held while this is used
static WANTS: Mutex<BTreeMap<i32, Lock>> = Mutex::new(BTreeMap::new());
// how many locks there are, so most files close with no look at LOCKS
static COUNT: AtomicUsize = AtomicUsize::new(0);

fn clashes(all: &[Lock], l: Lock) -> impl Iterator<Item = &Lock> {
	all.iter().filter(move |o| o.file == l.file && o.by != l.by && (o.write || l.write) && o.from < l.to && l.from < o.to)
}

fn find(all: &[Lock], l: &Lock) -> Option<Lock> {
	clashes(all, *l).min_by_key(|o| o.from).copied()
}

// Has program pid wait for l, unless one that's in the way waits for pid, maybe through others. Then this gives None,
// as none of them could go on. One that an open file has can be let go by any program, so those don't count
pub fn want(l: Lock, pid: i32) -> Option<Want> {
	let all = LOCKS.lock().unwrap();
	let mut wants = WANTS.lock().unwrap();
	let mut seen = BTreeSet::new();
	let mut next = vec![l];
	while let Some(l) = next.pop() {
		for o in clashes(&all, l) {
			let Owner::Proc(p) = o.by else { continue };
			if p == pid {
				return None;
			}
			if seen.insert(p) {
				next.extend(wants.get(&p));
			}
		}
	}
	wants.insert(pid, l);
	Some(Want(pid))
}

// A program waits while it has this
pub struct Want(i32);

impl Drop for Want {
	fn drop(&mut self) {
		let _all = LOCKS.lock().unwrap();
		WANTS.lock().unwrap().remove(&self.0);
	}
}

// The first lock that keeps l from being set
pub fn clash(l: &Lock) -> Option<Lock> {
	find(&LOCKS.lock().unwrap(), l)
}

// Sets l, or with un takes away what its owner has there. False when another's is in the way
pub fn set(l: Lock, un: bool) -> bool {
	let mut all = LOCKS.lock().unwrap();
	if !un && find(&all, &l).is_some() {
		return false;
	}
	let mut rest = Vec::new();
	all.retain(|o| {
		if o.file != l.file || o.by != l.by || o.from >= l.to || l.from >= o.to {
			return true;
		}
		// what sticks out on either side stays
		if o.from < l.from {
			rest.push(Lock { to: l.from, ..*o });
		}
		if o.to > l.to {
			rest.push(Lock { from: l.to, ..*o });
		}
		false
	});
	all.extend(rest);
	if !un {
		all.push(l);
	}
	COUNT.store(all.len(), Ordering::Relaxed);
	drop(all);
	// one that waits may have its turn, also when a write lock became a read one
	crate::proc::changed();
	true
}

pub fn any() -> bool {
	COUNT.load(Ordering::Relaxed) != 0
}

// Takes away all of an owner's locks, or those on one file
pub fn free(by: Owner, file: Option<Id>) {
	if !any() {
		return;
	}
	let mut all = LOCKS.lock().unwrap();
	let n = all.len();
	all.retain(|o| o.by != by || file.is_some_and(|f| f != o.file));
	COUNT.store(all.len(), Ordering::Relaxed);
	if all.len() < n {
		drop(all);
		crate::proc::changed();
	}
}
