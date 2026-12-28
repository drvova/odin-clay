// Times the kernels in Clay, those from Odin and those in TypeScript by turns, one a frame as Clay stops long calls.
// Prints: language, kernel, milliseconds, result.
import { scene } from "clay";
import { Object3D } from "three";
import { _start, engine, kernel, start } from "./odin/odin";
import { ALL } from "./kernels";

const WARM = 5, SAMPLES = 21;
interface Entry { language: string; name: string; run: () => number; took: number[]; }

_start();
start();
const objects: Object3D[] = [];
for (let i = 0; i < 1000; i += 1) { const o = new Object3D(); scene.add(o); objects.push(o); }
function engineTs(): number {
    let sum = 0;
    for (let i = 0; i < objects.length; i += 1) { const o = objects[i]!; o.position.set(i, 2, 1); sum += o.position.x; }
    return sum;
}

const entries: Entry[] = [];
ALL.forEach((k, i) => {
    entries.push({ language: "odin", name: k.name, run: () => kernel(i), took: [] });
    entries.push({ language: "ts", name: k.name, run: k.run, took: [] });
});
entries.push({ language: "odin", name: "engine", run: () => engine(2), took: [] });
entries.push({ language: "ts", name: "engine", run: engineTs, took: [] });

let turn = 0;
export function update(): void {
    const round = Math.floor(turn / entries.length);
    if (round >= WARM + SAMPLES) { return; }
    const entry = entries[turn % entries.length]!;
    turn += 1;
    const since = performance.now();
    const result = entry.run();
    const took = performance.now() - since;
    if (round >= WARM) { entry.took.push(took); }
    if (round === WARM + SAMPLES - 1) {
        entry.took.sort((a, b) => a - b);
        console.log(`RESULT ${entry.language} ${entry.name} ${entry.took[SAMPLES >> 1]!.toFixed(6)} ${result.toFixed(6)}`);
    }
}
