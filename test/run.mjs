// Prints what a WebAssembly file prints in this JavaScript engine: node run.mjs FILE.wasm
import { readFileSync } from "node:fs";
let memory, line = "";
const odin_env = {
    write: (_, at, count) => { line += Buffer.from(memory.buffer, at, count).toString(); },
    trap: () => { throw new Error("trap"); }, abort: () => { throw new Error("abort"); }, alert: () => {}, evaluate: () => {}, open: () => {}, time_sleep: () => {},
    time_now: () => BigInt(Date.now()), tick_now: () => performance.now(), sqrt: Math.sqrt, sin: Math.sin, cos: Math.cos, pow: Math.pow,
    fmuladd: (a, b, c) => a * b + c, ln: Math.log, exp: Math.exp, ldexp: (a, b) => a * 2 ** b, rand_bytes: (at, count) => crypto.getRandomValues(new Uint8Array(memory.buffer, at, count)),
};
const { instance } = await WebAssembly.instantiate(readFileSync(process.argv[2]), { odin_env });
memory = instance.exports.memory;
instance.exports._start();
process.stdout.write(line);
