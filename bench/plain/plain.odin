// Times the kernels without Clay, as a program of the computer or as WebAssembly in node. Prints: kernel, milliseconds, result.
package plain

import "../kernels"
import "core:fmt"
import "core:slice"
import "core:time"

WARM, SAMPLES :: 20, 31

main :: proc() {
	for kernel in kernels.ALL {
		took: [SAMPLES]f64
		result: f64
		for i in -WARM ..< SAMPLES {
			since := time.tick_now()
			result = kernel.run()
			if i >= 0 { took[i] = time.duration_milliseconds(time.tick_since(since)) }
		}
		slice.sort(took[:])
		fmt.printfln("RESULT %s %.6f %.6f", kernel.name, took[SAMPLES / 2], result)
	}
}
