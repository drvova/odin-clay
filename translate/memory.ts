// The memory of the Odin program, and what reads it from outside.
export const RING = MOST_PAGES * 65536; // from here on, what Clay gives to Odin
export const RING_SIZE = MOST_RING;
const memory = new ArrayBuffer(RING + RING_SIZE);
export const U8 = new Uint8Array(memory);
export const I8 = new Int8Array(memory);
export const U16 = new Uint16Array(memory);
export const I16 = new Int16Array(memory);
export const I32 = new Int32Array(memory);
export const F32 = new Float32Array(memory);
export const F64 = new Float64Array(memory);

// An Odin string, given by where it starts and how many bytes it has.
export function text(at: number, count: number): string {
    let out = "";
    let i = at;
    while (i < at + count) {
        const first = U8[i];
        const more = first < 0x80 ? 0 : first < 0xe0 ? 1 : first < 0xf0 ? 2 : 3;
        let code = more === 0 ? first : first & 0x3f >> more;
        for (let k = 1; k <= more; k += 1) { code = code << 6 | U8[i + k] & 0x3f; }
        out += code < 0x10000 ? String.fromCharCode(code) : String.fromCharCode(0xd7c0 + (code >> 10), 0xdc00 + (code & 0x3ff));
        i += more + 1;
    }
    return out;
}
