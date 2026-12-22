#!/usr/bin/env node
// Runs waxos's programs in node, on the same code the page uses. Mostly for the tests:
//   node web/node.js ROOT.tar.gz [CMD ARGS..]    with no command, runs the layer's init
import fs from 'node:fs';
import { gunzipSync } from 'node:zlib';
import { Worker, isMainThread, parentPort } from 'node:worker_threads';

if (isMainThread) {
	const { Kernel } = await import('./kernel.js');
	const [file, ...args] = process.argv.slice(2);
	if (!file) {
		console.error('usage: node.js ROOT.tar.gz [CMD ARGS..]');
		process.exit(2);
	}
	let tar = fs.readFileSync(file);
	if (tar[0] === 0x1f) tar = gunzipSync(tar);
	let reading = false;
	const k = new Kernel({
		tty: process.stdin.isTTY && process.stdout.isTTY,
		worker(onmessage, onerror) {
			const w = new Worker(new URL(import.meta.url));
			w.on('message', onmessage);
			w.on('error', onerror);
			return { post: (m) => w.postMessage(m), kill: () => w.terminate() };
		},
		write(fd, b) {
			for (let at = 0; at < b.length; ) {
				try {
					at += fs.writeSync(fd, b, at);
				} catch (e) {
					if (e.code === 'EPIPE') process.exit(1);
					if (e.code !== 'EAGAIN') throw e;
				}
			}
		},
		want() {
			if (!reading) {
				reading = true;
				process.stdin.on('data', (b) => {
					process.stdin.pause();
					// enter, as terminals mostly have it
					k.typed(new Uint8Array(b).map((c) => (c === 13 && process.stdin.isTTY ? 10 : c)));
				});
				process.stdin.on('end', () => k.end());
			}
			process.stdin.resume();
		},

		modes: ([lines]) => process.stdin.isTTY && process.stdin.setRawMode(!lines),
		size: () => (process.stdout.isTTY ? [process.stdout.rows, process.stdout.columns] : [0, 0]),
		exit: (status) => process.exit(status),
	});
	// ^\ still ends node
	if (process.stdin.isTTY) {
		process.on('SIGINT', () => k.interrupt(2));
		process.on('SIGTSTP', () => k.interrupt(20));
		process.stdout.on('resize', () => k.resized());
	}
	k.boot(new Uint8Array(tar));
	// args are strings with a char for each byte
	k.start(args.map((a) => Buffer.from(a).toString('latin1')));
} else {
	const { message } = await import('./proc.js');
	parentPort.on('message', (m) => message(m, (r) => parentPort.postMessage(r)));
}
