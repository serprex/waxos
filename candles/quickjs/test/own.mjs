// What a script here can count on, & what it can't
import * as std from 'qjs:std';
import * as os from 'qjs:os';
const eq = (a, b) => { if (a !== b) throw Error(`wanted ${b}, got ${a}`); };
eq(scriptArgs.slice(1).join('|'), 'a|b c');
eq(os.exec(['sh', '-c', 'exit 3']), 3);
const p = std.popen('echo from sh', 'r');
eq(p.getline(), 'from sh');
p.close();
const f = std.open('f', 'w+');
f.puts('waxwing');
f.seek(3, std.SEEK_SET);
eq(f.readAsString(), 'wing');
f.close();
eq(os.stat('f')[0].size, 7);
eq(typeof Atomics, 'undefined');
eq(typeof os.Worker, 'undefined');
// too deep is an error it can catch
let depth = f => 1 + depth(f);
try { depth(); eq(1, 0); } catch (e) { eq(e.name, 'RangeError'); }
eq(Math.random() !== Math.random(), true);
await new Promise(r => os.setTimeout(r, 10));
