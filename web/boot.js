// The worker that runs the kernel for the page, with the layer named after the ? in its URL. From the page it gets
// { start }, { size: [rows, cols] }, { line: bytes }, or keys, { eof }, { intr: signal } & { shown: bytes }, & gives
// { out: bytes }, { modes: [lines, echo, signals], chars } & { exit: status }
import { Kernel } from './kernel.js';

// how much output can wait to be shown before programs wait too
const MOST = 1 << 18;
let waiting = 0;
let size = [0, 0];

const k = new Kernel({
	tty: true,
	worker(onmessage, onerror) {
		const w = new Worker(new URL('worker.js', import.meta.url), { type: 'module' });
		w.onmessage = (e) => onmessage(e.data);
		w.onerror = onerror;
		return { post: (m) => w.postMessage(m), kill: () => w.terminate() };
	},
	write(_fd, b) {
		waiting += b.length;
		postMessage({ out: b });
	},
	full: () => waiting > MOST,
	want() {},
	modes: (modes, chars) => postMessage({ modes, chars }),
	size: () => size,
	exit: (status) => postMessage({ exit: status }),
});

const ready = (async () => {
	const file = location.search.slice(1) + '.tar.gz';
	const r = await fetch(file);
	if (!r.ok) throw new Error(`${file}: ${r.status}`);
	let b = new Uint8Array(await r.arrayBuffer());
	// some servers unpack it on the way
	if (b[0] === 0x1f) b = new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer());
	k.boot(b);
})();

onmessage = async ({ data: m }) => {
	if (m.start) {
		try {
			await ready;
			k.start([]);
		} catch (e) {
			postMessage({ error: String(e.message ?? e) });
		}
	} else if (m.line) k.typed(m.line);
	else if (m.eof) k.typed(null);
	else if (m.intr) k.interrupt(m.intr);
	else if (m.size) {
		const same = m.size.every((n, i) => n === size[i]);
		size = m.size;
		if (!same) k.resized();
	} else if (m.shown) {
		waiting -= m.shown;
		if (waiting <= MOST) k.wrote();
	}
};
