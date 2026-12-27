// Runs the start of an Odin program while it is built and keeps its memory as it is afterwards, so that Clay need not do that work again:
// node prepare.mjs FILE.wasm MEMORY.bin. It calls main and then, if there is one, the export `prepare`. Neither may ask anything of the engine.
import { readFileSync, writeFileSync } from "node:fs";
const [file, out] = process.argv.slice(2);
const module = new WebAssembly.Module(readFileSync(file));
let memory;
const odin_env = {
    write: (_, at, count) => process.stdout.write(Buffer.from(memory.buffer, at, count).toString()),
    trap: () => { throw new Error("Odin stopped"); }, abort: () => { throw new Error("Odin stopped"); }, alert: () => {}, evaluate: () => {}, open: () => {}, time_sleep: () => {},
    time_now: () => BigInt(Date.now()) * 1000000n, tick_now: () => performance.now(), sqrt: Math.sqrt, sin: Math.sin, cos: Math.cos, pow: Math.pow,
    fmuladd: (a, b, c) => a * b + c, ln: Math.log, exp: Math.exp, ldexp: (a, b) => a * 2 ** b, rand_bytes: (at, count) => crypto.getRandomValues(new Uint8Array(memory.buffer, at, count)),
};
const imports = { odin_env };
for (const { module: from, name } of WebAssembly.Module.imports(module)) {
    if (from !== "odin_env") { (imports[from] ??= {})[name] = () => { throw new Error(`${from}.${name} was called while the program was being built`); }; }
}
const { exports } = new WebAssembly.Instance(module, imports);
memory = exports.memory;
exports._start();
exports.prepare?.();
writeFileSync(out, new Uint8Array(memory.buffer));
