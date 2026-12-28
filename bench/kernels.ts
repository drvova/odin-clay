// The work of kernels/kernels.odin as one writes it in TypeScript. Runs in Clay and in node.
export interface Kernel { name: string; run: () => number; }

function fib(n: number): number { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
function calls(): number { return fib(25); }

const SIEVE = 300_000;
const composite = new Uint8Array(SIEVE);
function sieve(): number {
    composite.fill(0);
    let count = 0;
    for (let i = 2; i < SIEVE; i += 1) {
        if (composite[i] !== 0) { continue; }
        count += 1;
        for (let j = i * 2; j < SIEVE; j += i) { composite[j] = 1; }
    }
    return count;
}

function hash(): number {
    let h = 2166136261;
    for (let i = 0; i < 500_000; i += 1) { h = Math.imul(h ^ (i & 255), 16777619); h ^= h >>> 13; }
    return h >>> 0;
}

interface Body { x: number; y: number; z: number; vx: number; vy: number; vz: number; mass: number; }
function bodies(): number {
    const all: Body[] = [];
    for (let k = 0; k < 5; k += 1) { all.push({ x: k * 3, y: k * k, z: k * 0.5, vx: 0.1 * k, vy: 0.2, vz: -0.1 * k, mass: 1 + k }); }
    for (let step = 0; step < 5000; step += 1) {
        for (let i = 0; i < all.length; i += 1) {
            const a = all[i]!;
            for (let j = i + 1; j < all.length; j += 1) {
                const b = all[j]!;
                const dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z;
                const d = dx * dx + dy * dy + dz * dz + 0.01;
                const pull = 0.001 / (d * Math.sqrt(d));
                a.vx -= dx * b.mass * pull; a.vy -= dy * b.mass * pull; a.vz -= dz * b.mass * pull;
                b.vx += dx * a.mass * pull; b.vy += dy * a.mass * pull; b.vz += dz * a.mass * pull;
            }
        }
        for (const b of all) { b.x += b.vx * 0.001; b.y += b.vy * 0.001; b.z += b.vz * 0.001; }
    }
    return all[0]!.x + all[1]!.y + all[4]!.z;
}

const SIDE = 80;
const left = new Float32Array(SIDE * SIDE), right = new Float32Array(SIDE * SIDE), product = new Float32Array(SIDE * SIDE);
function matrixProduct(): number {
    for (let i = 0; i < SIDE * SIDE; i += 1) { left[i] = i % 7; right[i] = i % 5; }
    for (let row = 0; row < SIDE; row += 1) {
        for (let column = 0; column < SIDE; column += 1) {
            let sum = 0;
            for (let k = 0; k < SIDE; k += 1) { sum += left[row * SIDE + k]! * right[k * SIDE + column]!; }
            product[row * SIDE + column] = sum;
        }
    }
    let total = 0;
    for (let i = 0; i < product.length; i += 1) { total += product[i]!; }
    return total;
}

const MANY = 20_000;
const numbers = new Int32Array(MANY);
function swap(a: number, b: number): void { const kept = numbers[a]!; numbers[a] = numbers[b]!; numbers[b] = kept; }
function sink(from: number, end: number): void {
    let at = from;
    while (true) {
        let child = at * 2 + 1;
        if (child >= end) { return; }
        if (child + 1 < end && numbers[child + 1]! > numbers[child]!) { child += 1; }
        if (numbers[at]! >= numbers[child]!) { return; }
        swap(at, child);
        at = child;
    }
}
function sort(): number {
    let seed = 1;
    for (let i = 0; i < MANY; i += 1) { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; numbers[i] = seed >>> 8; }
    for (let i = MANY / 2 - 1; i >= 0; i -= 1) { sink(i, MANY); }
    for (let end = MANY - 1; end > 0; end -= 1) { swap(0, end); sink(0, end); }
    for (let i = 1; i < MANY; i += 1) { if (numbers[i - 1]! > numbers[i]!) { return -1; } }
    return numbers[MANY / 2]!;
}

function counts(): number {
    const seen = new Map<number, number>();
    for (let i = 0; i < 20_000; i += 1) { const key = i * 7919 % 5003; seen.set(key, (seen.get(key) ?? 0) + (i & 3)); }
    let total = 0;
    for (let i = 0; i < 5003; i += 1) { total += (seen.get(i) ?? 0) * (i & 7); }
    return total;
}

export const ALL: Kernel[] = [
    { name: "calls", run: calls }, { name: "sieve", run: sieve }, { name: "hash", run: hash }, { name: "bodies", run: bodies },
    { name: "matrix", run: matrixProduct }, { name: "sort", run: sort }, { name: "map", run: counts },
];
