// Times the kernels in TypeScript in node, as plain/plain.odin does.
import { ALL } from "./kernels.ts";
const WARM = 20, SAMPLES = 31;
for (const { name, run } of ALL) {
    const took = [];
    let result = 0;
    for (let i = -WARM; i < SAMPLES; i += 1) {
        const since = performance.now();
        result = run();
        if (i >= 0) { took.push(performance.now() - since); }
    }
    took.sort((a, b) => a - b);
    console.log(`RESULT ${name} ${took[SAMPLES >> 1].toFixed(6)} ${result.toFixed(6)}`);
}
