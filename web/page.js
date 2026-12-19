// The terminal. Programs read whole lines, so the line being typed is an editable span after
// the output, & goes to the kernel (in boot.js) on enter
const term = document.getElementById('term');
const out = document.getElementById('out').firstChild;
const input = document.getElementById('in');
// how much output is kept
const KEEP = 200000;

let kernel = null;
let running = false;

// Adds text to the output, doing what \b, \r & the few escapes a plain terminal has say
function show(s) {
	const end = term.scrollHeight - term.scrollTop - term.clientHeight < 40;
	// colours & the like are dropped, & clearing the screen clears it all
	const clear = Math.max(s.lastIndexOf('\x1b[2J'), s.lastIndexOf('\x1bc'));
	if (clear >= 0) {
		out.data = '';
		s = s.slice(clear);
	}
	s = s.replace(/\x1b(\[[0-9;?]*[ -/]*[@-~]|[@-Z\\-_c])/g, '').replace(/\r+\n/g, '\n').replace(/[\x07\0]/g, '');
	for (const part of s.split(/([\b\r])/)) {
		if (part === '\b') {
			if (out.length && !out.data.endsWith('\n')) out.deleteData(out.length - 1, 1);
		} else if (part === '\r') {
			const n = out.data.lastIndexOf('\n') + 1;
			out.deleteData(n, out.length - n);
		} else out.appendData(part);
	}
	if (out.length > KEEP * 1.5) out.deleteData(0, out.data.indexOf('\n', out.length - KEEP) + 1);
	if (end) term.scrollTop = term.scrollHeight;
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
	if (e.inputType === 'insertParagraph' || e.inputType === 'insertLineBreak') {
		e.preventDefault();
		enter();
	}
});

input.addEventListener('keydown', (e) => {
	if (e.isComposing) return;
	const many = input.textContent.includes('\n');
	if (e.ctrlKey && !e.altKey && !e.metaKey) {
		const k = e.key.toLowerCase();
		// with text selected, ^C is copy
		if (k === 'c' && !e.shiftKey && getSelection().isCollapsed) {
			show(input.textContent + '^C\n');
			set('');
			at = history.length;
			if (running) kernel.postMessage({ intr: true });
		} else if (k === 'd') {
			if (!input.textContent && running) kernel.postMessage({ eof: true });
		} else if (k === 'l') {
			// keeps the line with the prompt
			out.data = out.data.slice(out.data.lastIndexOf('\n') + 1);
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
	'posix-c-dev': "echo 'int puts(const char *); int main(void) { puts(\"hi\"); }' >a.c; c17 a.c && ./a.out",
	lua: "print(2 ^ 10)    for l in io.lines('/src/lua/layer.conf') do print(l) end",
	luwa: 'print(2 ^ 10)    for i = 1, 3 do print(i) end',
};

// Fills the menu, & gives the layer to run: ?layer= in the page's URL, or the first.
// Picking another loads the page again, as that stops everything the old one had
async function pick() {
	const r = await fetch('layers');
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
		} else if (m.exit !== undefined) {
			flush();
			running = false;
			show(`\n[ended with status ${m.exit}. Enter starts it again]\n`);
		} else if (m.error) show(`waxos: ${m.error}\n`);
	};
	show(`waxos's ${layer} layer, running in this page. Files are kept until it's closed or reloaded.\n`);
	if (TRY[layer]) show(`Try: ${TRY[layer]}\n`);
	show('\n');
	start();
	set('');
}

main().catch((e) => show(`waxos: ${e.message ?? e}\n`));
