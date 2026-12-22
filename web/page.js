// The terminal. While programs read whole lines, the line being typed is an editable span after the output, & goes to
// the kernel (in boot.js) on enter. A program that takes each key, as vi, gets them as they're typed
import { Term } from './term.js';

const term = document.getElementById('term');
const out = document.getElementById('out').firstChild;
// what can still change: the last line, or a full-screen program's rows
const live = document.getElementById('live');
const input = document.getElementById('in');
// how much output is kept
const KEEP = 200000;

let kernel = null;
let running = false;
const screen = new Term();
// the terminal's modes: whole lines, echo & signals
let modes = [1, 1, 1];

// Adds text to the output & draws what changed
function show(s) {
	const end = term.scrollHeight - term.scrollTop - term.clientHeight < 40;
	screen.write(s);
	const { done, cleared, rows } = screen.take();
	if (cleared) out.data = '';
	out.appendData(done);
	if (out.length > KEEP * 1.5) out.deleteData(0, out.data.indexOf('\n', out.length - KEEP) + 1);
	const nodes = [];
	rows.forEach((parts, i) => {
		if (i) nodes.push('\n');
		for (const [text, a, cursor] of parts) {
			if (!a && !cursor) {
				nodes.push(text);
				continue;
			}
			const e = document.createElement('span');
			e.textContent = text;
			e.className = [cursor && 'cursor', a & 2 && 'bold', a & 16 && 'under', a & 128 && 'standout'].filter(Boolean).join(' ');
			nodes.push(e);
		}
	});
	live.replaceChildren(...nodes);
	if (end) term.scrollTop = term.scrollHeight;
}

function setModes(m) {
	flush();
	modes = m;
	// the editable span stays, to have the focus & a phone's keyboard, but the cursor is drawn
	if (!m[0]) set('');
	input.classList.toggle('raw', !m[0]);
	screen.setRaw(!m[0]);
	show('');
}

// how many rows & columns there's room for
function measure() {
	const e = document.createElement('span');
	e.textContent = 'x'.repeat(100);
	e.style.whiteSpace = 'pre';
	term.append(e);
	const { width, height } = e.getBoundingClientRect();
	e.remove();
	const css = getComputedStyle(term);
	const cols = Math.floor((term.clientWidth - parseFloat(css.paddingLeft) - parseFloat(css.paddingRight)) / (width / 100));
	const line = parseFloat(css.lineHeight) || height;
	const rows = Math.floor((term.clientHeight - parseFloat(css.paddingTop) - parseFloat(css.paddingBottom)) / line);
	screen.size(rows, cols);
	kernel?.postMessage({ size: [screen.rows, screen.cols] });
}

// output is shown a few times a second at most, as a program can write faster than we can draw
let queue = [];
let timer = 0;
let utf8 = new TextDecoder();
function flush() {
	timer = 0;
	let s = '';
	let n = 0;
	for (const b of queue) {
		s += utf8.decode(b, { stream: true });
		n += b.length;
	}
	queue = [];
	show(s);
	if (n) kernel.postMessage({ shown: n });
}

function start() {
	running = true;
	kernel.postMessage({ start: true });
}

function send(line) {
	show(line + '\n');
	if (running) kernel.postMessage({ line: new TextEncoder().encode(line + '\n') });
}

const history = [];
let at = 0;
// what was typed before going back in history
let draft = '';

// focus alone puts no cursor in an empty span in Firefox, so it's placed too
function set(s) {
	input.textContent = s;
	input.focus();
	getSelection().selectAllChildren(input);
	getSelection().collapseToEnd();
}

function enter() {
	const s = input.textContent.replace(/\n$/, '');
	set('');
	if (!running) {
		show('\n');
		if (kernel) start();
		return;
	}
	// pasted text can have more than one line
	for (const line of s.split('\n')) {
		if (line.trim() && history.at(-1) !== line) history.push(line);
		send(line);
	}
	at = history.length;
	term.scrollTop = term.scrollHeight;
}

// enter comes as one of these, also from a phone's keyboard
input.addEventListener('beforeinput', (e) => {
	if (!modes[0]) {
		// letters, a phone's too. A composed one comes at its end
		if (e.isComposing) return;
		e.preventDefault();
		if (e.inputType === 'insertParagraph' || e.inputType === 'insertLineBreak') keys('\n');
		else if (e.inputType === 'deleteContentBackward') keys('\x7f');
		else keys(e.data ?? e.dataTransfer?.getData('text/plain') ?? '');
		return;
	}
	if (e.inputType === 'insertParagraph' || e.inputType === 'insertLineBreak') {
		e.preventDefault();
		enter();
	}
});

input.addEventListener('compositionend', (e) => {
	if (modes[0]) return;
	keys(e.data);
	input.textContent = '';
});

function keys(s) {
	if (s && running) kernel.postMessage({ line: new TextEncoder().encode(s) });
}

// what the other keys send
const KEYS = {
	Enter: '\n', Backspace: '\x7f', Tab: '\t', Escape: '\x1b', ArrowUp: '\x1b[A', ArrowDown: '\x1b[B', ArrowRight: '\x1b[C', ArrowLeft: '\x1b[D',
	Home: '\x1b[H', End: '\x1b[F', Insert: '\x1b[2~', Delete: '\x1b[3~', PageUp: '\x1b[5~', PageDown: '\x1b[6~',
};
// the keys that send a signal, when the modes say so
const SIGNALS = { '\x03': 2, '\x1c': 3, '\x1a': 20 };

// a key for a program that takes each
function rawKey(e) {
	let s = KEYS[e.key];
	if (e.ctrlKey && !e.altKey && !e.metaKey && !e.shiftKey && /^[a-z[\]\\]$/i.test(e.key)) {
		// with text selected, ^C is copy
		if (e.key === 'c' && !getSelection().isCollapsed) return;
		s = String.fromCharCode(e.key.toUpperCase().charCodeAt(0) & 31);
	} else if (e.ctrlKey && (e.key === '^' || e.key === '_')) s = String.fromCharCode(e.key.charCodeAt(0) & 31);
	if (!s) return;
	e.preventDefault();
	if (modes[2] && SIGNALS[s]) {
		if (running) kernel.postMessage({ intr: SIGNALS[s] });
	} else keys(s);
}

input.addEventListener('keydown', (e) => {
	if (e.isComposing) return;
	if (!modes[0]) return rawKey(e);
	const many = input.textContent.includes('\n');
	if (e.ctrlKey && !e.altKey && !e.metaKey) {
		const k = e.key.toLowerCase();
		// with text selected, ^C is copy
		if ((k === 'c' && !e.shiftKey && getSelection().isCollapsed) || (k === 'z' && !input.textContent) || k === '\\') {
			show(`${input.textContent}^${k.toUpperCase()}\n`);
			set('');
			at = history.length;
			if (running) kernel.postMessage({ intr: { c: 2, z: 20, '\\': 3 }[k] });
		} else if (k === 'd') {
			if (!input.textContent && running) kernel.postMessage({ eof: true });
		} else if (k === 'l') {
			// keeps the line with the prompt
			out.data = '';
		} else if (k === 'u') set('');
		else return;
	} else if (e.key === 'ArrowUp' && !many) {
		if (!at) return;
		if (at === history.length) draft = input.textContent;
		set(history[--at]);
	} else if (e.key === 'ArrowDown' && !many) {
		if (at >= history.length) return;
		at++;
		set(at === history.length ? draft : history[at]);
	} else return;
	e.preventDefault();
});

// a click anywhere puts the cursor on the line, unless it selected something
term.addEventListener('click', (e) => {
	if (getSelection().isCollapsed && !input.contains(e.target)) set(input.textContent);
});

// Whether the page can have shared memory, reloading it once for the service worker to add the headers
async function isolate() {
	if (self.crossOriginIsolated) {
		sessionStorage.removeItem('reloaded');
		return true;
	}
	if (!navigator.serviceWorker) {
		show('This needs https, or localhost, & a browser with service workers.\n');
		return false;
	}
	await navigator.serviceWorker.register('sw.js');
	await navigator.serviceWorker.ready;
	if (sessionStorage.getItem('reloaded')) {
		show('This browser has shared memory turned off here, which waxos needs.\n');
		return false;
	}
	sessionStorage.setItem('reloaded', '1');
	location.reload();
	return false;
}

// what to try in each layer
const TRY = {
	posix: "ls /bin    cal    awk 'BEGIN { print 2 ^ 10 }'    sh /test/run.sh",
	'posix-upe': 'man vi    vi notes    set -o vi    sleep 9 & jobs',
	'posix-c-dev': "echo 'int puts(const char *); int main(void) { puts(\"hi\"); }' >a.c; c17 a.c && ./a.out",
	lua: "print(2 ^ 10)    for l in io.lines('/src/lua/layer.sh') do print(l) end",
	luwa: 'print(2 ^ 10)    for i = 1, 3 do print(i) end',
};

// Fills the menu, & gives the layer to run: ?layer= in the page's URL, or the first.
// Picking another loads the page again, as that stops everything the old one had
async function pick() {
	const r = await fetch('layers', { cache: 'no-cache' });
	if (!r.ok) throw new Error(`layers: ${r.status}`);
	const names = (await r.text()).split('\n').filter(Boolean);
	const asked = new URLSearchParams(location.search).get('layer');
	const layer = names.includes(asked) ? asked : names[0];
	const menu = document.getElementById('layer');
	menu.replaceChildren(...names.map((n) => new Option(n, n, n === layer, n === layer)));
	menu.addEventListener('change', () => (location.search = '?layer=' + menu.value));
	document.getElementById('pick').hidden = names.length < 2;
	return layer;
}

async function main() {
	out.data = '';
	if (!(await isolate())) return;
	const layer = await pick();
	kernel = new Worker('boot.js?' + layer, { type: 'module' });
	kernel.onerror = (e) => show(`\nwaxos: ${e.message ?? "a script didn't load"}\n`);
	kernel.onmessage = ({ data: m }) => {
		if (m.out) {
			queue.push(m.out);
			timer ||= setTimeout(flush, 16);
		} else if (m.modes) setModes(m.modes);
		else if (m.exit !== undefined) {
			setModes([1, 1, 1]);
			running = false;
			show(`\n[ended with status ${m.exit}. Enter starts it again]\n`);
		} else if (m.error) show(`waxos: ${m.error}\n`);
	};
	show(`waxos's ${layer} layer, running in this page. Files are kept until it's closed or reloaded.\n`);
	if (TRY[layer]) show(`Try: ${TRY[layer]}\n`);
	show('\n');
	measure();
	addEventListener('resize', measure);
	start();
	set('');
}

main().catch((e) => show(`waxos: ${e.message ?? e}\n`));
