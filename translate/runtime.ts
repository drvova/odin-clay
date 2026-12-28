// What WebAssembly has and Clay's TypeScript lacks. A whole number of 64 bits is a pair of 32 bits, and
// `state.high` holds the upper half of the last one that a function gave.
const scratch = new ArrayBuffer(8);
const scratch_whole = new Int32Array(scratch);
const scratch_float = new Float32Array(scratch);
const scratch_double = new Float64Array(scratch);

export function trap(): void { throw new Error("Odin stopped"); }
export function memory_grow(more: number): number {
    if (state.pages + more > MOST_PAGES) { return -1; }
    state.pages += more;
    return state.pages - more;
}
// Clay takes about as long to begin a copy of any size as a loop over 64 bytes takes. `set` copes with parts that overlap.
const SMALL = 64;
export function memory_copy(to: number, from: number, count: number): void {
    if (count <= 0) { return; }
    if (count > SMALL || ((to | from | count) & 3) !== 0) { U8.set(U8.subarray(from, from + count), to); return; }
    const words = count / 4;
    const goal = to / 4;
    const source = from / 4;
    if (to <= from) { for (let i = 0; i < words; i += 1) { I32[goal + i] = I32[source + i]; } } else { for (let i = words - 1; i >= 0; i -= 1) { I32[goal + i] = I32[source + i]; } }
}
export function memory_fill(to: number, value: number, count: number): void {
    if (count <= 0) { return; }
    if (count > SMALL || ((to | count) & 3) !== 0) { U8.fill(value & 255, to, to + count); return; }
    const word = Math.imul(value & 255, 0x01010101);
    for (let i = to / 4; i < (to + count) / 4; i += 1) { I32[i] = word; }
}
export function load_I16(at: number): number { return (at & 1) === 0 ? I16[at / 2] : (U8[at] | U8[at + 1] << 8) << 16 >> 16; }
export function load_U16(at: number): number { return (at & 1) === 0 ? U16[at / 2] : U8[at] | U8[at + 1] << 8; }
export function load_I32(at: number): number { return (at & 3) === 0 ? I32[at / 4] : U8[at] | U8[at + 1] << 8 | U8[at + 2] << 16 | U8[at + 3] << 24; }
export function load_F32(at: number): number { return (at & 3) === 0 ? F32[at / 4] : float_of(load_I32(at)); }
export function load_F64(at: number): number { return (at & 7) === 0 ? F64[at / 8] : double_of(load_I32(at), load_I32(at + 4)); }
export function store_U16(at: number, value: number): void { U8[at] = value & 255; U8[at + 1] = value >> 8 & 255; }
export function store_I32(at: number, value: number): void { if ((at & 3) === 0) { I32[at / 4] = value; return; } store_U16(at, value); store_U16(at + 2, value >> 16); }
export function store_F32(at: number, value: number): void { if ((at & 3) === 0) { F32[at / 4] = value; return; } store_I32(at, bits_of(value)); }
export function store_F64(at: number, value: number): void { if ((at & 7) === 0) { F64[at / 8] = value; return; } store_I32(at, wide_bits_of(value)); store_I32(at + 4, state.high); }
export function bits_of(value: number): number { scratch_float[0] = value; return scratch_whole[0]; }
export function float_of(bits: number): number { scratch_whole[0] = bits; return scratch_float[0]; }
export function wide_bits_of(value: number): number { scratch_double[0] = value; state.high = scratch_whole[1]; return scratch_whole[0]; }
export function double_of(low: number, upper: number): number { scratch_whole[0] = low; scratch_whole[1] = upper; return scratch_double[0]; }

export function divide(a: number, b: number): number { if (b === 0) { trap(); } return a / b | 0; }
export function divide_unsigned(a: number, b: number): number { if (b === 0) { trap(); } return Math.floor((a >>> 0) / (b >>> 0)) | 0; }
export function rest(a: number, b: number): number { if (b === 0) { trap(); } return a % b | 0; }
export function rest_unsigned(a: number, b: number): number { if (b === 0) { trap(); } return (a >>> 0) % (b >>> 0) | 0; }
export function ctz(a: number): number { return a === 0 ? 32 : 31 - Math.clz32(a & -a); }
export function popcount(a: number): number {
    const pairs = a - (a >>> 1 & 0x55555555);
    const fours = (pairs & 0x33333333) + (pairs >>> 2 & 0x33333333);
    return Math.imul(fours + (fours >>> 4) & 0x0f0f0f0f, 0x01010101) >>> 24;
}
export function turn_left(a: number, n: number): number { return (n & 31) === 0 ? a : a << (n & 31) | a >>> 32 - (n & 31); }
export function turn_right(a: number, n: number): number { return turn_left(a, 32 - (n & 31)); }
export function nearest(a: number): number {
    const down = Math.floor(a);
    if (a - down !== 0.5) { return a - down < 0.5 ? down : down + 1; }
    return down % 2 === 0 ? down : down + 1;
}
export function copy_sign(a: number, b: number): number { return b < 0 || (b === 0 && 1 / b < 0) ? -Math.abs(a) : Math.abs(a); }
export function whole(a: number): number { return a >= 2147483647 ? 2147483647 : a <= -2147483648 ? -2147483648 : a === a ? Math.trunc(a) : 0; }
export function whole_unsigned(a: number): number { return a >= 4294967295 ? -1 : a > 0 ? Math.floor(a) | 0 : 0; }

export function wide_add(a: number, a2: number, b: number, b2: number): number {
    const low = (a >>> 0) + (b >>> 0);
    state.high = a2 + b2 + (low > 4294967295 ? 1 : 0) | 0;
    return low | 0;
}
export function wide_subtract(a: number, a2: number, b: number, b2: number): number {
    const low = (a >>> 0) - (b >>> 0);
    state.high = a2 - b2 - (low < 0 ? 1 : 0) | 0;
    return low | 0;
}
// The product as f64 is wrong by less than 2 ** 12. Without its lower half, which is known, it is a multiple of 2 ** 32, so rounding finds it.
export function wide_multiply(a: number, a2: number, b: number, b2: number): number {
    const low = Math.imul(a, b);
    state.high = Math.floor(((a >>> 0) * (b >>> 0) - (low >>> 0)) / 4294967296 + 0.5) + Math.imul(a, b2) + Math.imul(a2, b) | 0;
    return low;
}
// Long division; `state.left` and `state.left_high` hold the rest.
export function wide_divide_unsigned(a: number, a2: number, b: number, b2: number): number {
    if (b === 0 && b2 === 0) { trap(); }
    if ((a2 >>> 0) < 2097152 && (b2 >>> 0) < 2097152) { // both are exact as f64
        const over = wide_number_unsigned(a, a2);
        const under = wide_number_unsigned(b, b2);
        let times = Math.floor(over / under);
        if (times * under > over) { times -= 1; }
        state.left = wide_whole(over - times * under);
        state.left_high = state.high;
        return wide_whole(times);
    }
    let low = 0;
    let upper = 0;
    let r = 0;
    let r2 = 0;
    for (let i = 63; i >= 0; i -= 1) {
        const carry = r2 < 0;
        r2 = r2 << 1 | r >>> 31;
        r = r << 1 | (i > 31 ? a2 >>> i - 32 & 1 : a >>> i & 1);
        if (carry || !wide_less_unsigned(r, r2, b, b2)) {
            r = wide_subtract(r, r2, b, b2);
            r2 = state.high;
            if (i > 31) { upper |= 1 << i - 32; } else { low |= 1 << i; }
        }
    }
    state.left = r;
    state.left_high = r2;
    state.high = upper;
    return low;
}
export function wide_rest_unsigned(a: number, a2: number, b: number, b2: number): number { wide_divide_unsigned(a, a2, b, b2); state.high = state.left_high; return state.left; }
export function wide_divide(a: number, a2: number, b: number, b2: number): number {
    const x = a2 < 0 ? wide_subtract(0, 0, a, a2) : a;
    const x2 = a2 < 0 ? state.high : a2;
    const y = b2 < 0 ? wide_subtract(0, 0, b, b2) : b;
    const y2 = b2 < 0 ? state.high : b2;
    const times = wide_divide_unsigned(x, x2, y, y2);
    return (a2 ^ b2) < 0 ? wide_subtract(0, 0, times, state.high) : times;
}
export function wide_rest(a: number, a2: number, b: number, b2: number): number {
    const x = a2 < 0 ? wide_subtract(0, 0, a, a2) : a;
    const x2 = a2 < 0 ? state.high : a2;
    const y = b2 < 0 ? wide_subtract(0, 0, b, b2) : b;
    const y2 = b2 < 0 ? state.high : b2;
    const r = wide_rest_unsigned(x, x2, y, y2);
    return a2 < 0 ? wide_subtract(0, 0, r, state.high) : r;
}
export function wide_shift_left(a: number, a2: number, by: number, _: number): number {
    const n = by & 63;
    if (n === 0) { state.high = a2; return a; }
    if (n > 31) { state.high = a << n - 32; return 0; }
    state.high = a2 << n | a >>> 32 - n;
    return a << n;
}
export function wide_shift_right_unsigned(a: number, a2: number, by: number, _: number): number {
    const n = by & 63;
    if (n === 0) { state.high = a2; return a; }
    if (n > 31) { state.high = 0; return a2 >>> n - 32 | 0; }
    state.high = a2 >>> n | 0;
    return a >>> n | a2 << 32 - n;
}
export function wide_shift_right(a: number, a2: number, by: number, _: number): number {
    const n = by & 63;
    if (n === 0) { state.high = a2; return a; }
    if (n > 31) { state.high = a2 >> 31; return a2 >> n - 32; }
    state.high = a2 >> n;
    return a >>> n | a2 << 32 - n;
}
export function wide_turn_left(a: number, a2: number, by: number, _: number): number {
    const n = by & 63;
    const low = wide_shift_left(a, a2, n, 0);
    const upper = state.high;
    if (n === 0) { return low; }
    const under = wide_shift_right_unsigned(a, a2, 64 - n, 0);
    state.high = state.high | upper;
    return low | under;
}
export function wide_turn_right(a: number, a2: number, by: number, _: number): number { return wide_turn_left(a, a2, 64 - (by & 63), 0); }
export function wide_clz(a: number, a2: number): number { state.high = 0; return a2 === 0 ? 32 + Math.clz32(a) : Math.clz32(a2); }
export function wide_ctz(a: number, a2: number): number { state.high = 0; return a === 0 ? 32 + ctz(a2) : ctz(a); }
export function wide_popcount(a: number, a2: number): number { state.high = 0; return popcount(a) + popcount(a2); }
export function wide_less(a: number, a2: number, b: number, b2: number): boolean { return a2 < b2 || (a2 === b2 && (a >>> 0) < (b >>> 0)); }
export function wide_less_unsigned(a: number, a2: number, b: number, b2: number): boolean { return (a2 >>> 0) < (b2 >>> 0) || (a2 === b2 && (a >>> 0) < (b >>> 0)); }
export function wide_number(a: number, a2: number): number { return a2 * 4294967296 + (a >>> 0); }
export function wide_number_unsigned(a: number, a2: number): number { return (a2 >>> 0) * 4294967296 + (a >>> 0); }
export function wide_whole(a: number): number {
    if (!(a > -9223372036854775808)) { state.high = a === a ? -2147483648 : 0; return 0; }
    if (a >= 9223372036854775807) { state.high = 2147483647; return -1; }
    const cut = Math.trunc(a);
    const upper = Math.floor(cut / 4294967296);
    state.high = upper | 0;
    return cut - upper * 4294967296 | 0;
}
export function wide_whole_unsigned(a: number): number {
    if (!(a > 0)) { state.high = 0; return 0; }
    if (a >= 18446744073709551615) { state.high = -1; return -1; }
    const cut = Math.floor(a);
    const upper = Math.floor(cut / 4294967296);
    state.high = upper | 0;
    return cut - upper * 4294967296 | 0;
}

// What Odin's own libraries ask of a browser.
let printed = "";
export function odin_env_write(_: number, at: number, count: number): void {
    printed += text(at, count);
    const end = printed.lastIndexOf("\n");
    if (end < 0) { return; }
    console.log(printed.slice(0, end));
    printed = printed.slice(end + 1);
}
export function odin_env_trap(): void { trap(); }
export function odin_env_abort(): void { trap(); }
export function odin_env_alert(at: number, count: number): void { console.log(text(at, count)); }
export function odin_env_time_now(): number { return wide_whole(Date.now()); }
export function odin_env_tick_now(): number { return performance.now(); }
export function odin_env_sqrt(a: number): number { return Math.sqrt(a); }
export function odin_env_sin(a: number): number { return Math.sin(a); }
export function odin_env_cos(a: number): number { return Math.cos(a); }
export function odin_env_pow(a: number, b: number): number { return Math.pow(a, b); }
export function odin_env_fmuladd(a: number, b: number, c: number): number { return a * b + c; }
export function odin_env_ln(a: number): number { return Math.log(a); }
export function odin_env_exp(a: number): number { return Math.exp(a); }
export function odin_env_ldexp(a: number, b: number): number { return a * Math.pow(2, b); }
export function odin_env_rand_bytes(at: number, count: number): void { for (let i = 0; i < count; i += 1) { U8[at + i] = Math.floor(Math.random() * 256); } }
