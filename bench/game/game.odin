// The kernels for Clay, and one that calls the engine. ../main.ts takes the time.
package game

import "../../clay"
import "../kernels"
import "base:runtime"

OBJECTS :: 1000
objects: [OBJECTS]clay.Object3D

main :: proc() {}

@(export)
start :: proc "c" () {
	context = runtime.default_context()
	for &o in objects { o = clay.object3d_new(); clay.object3d_add(clay.scene(), o) }
}

@(export)
kernel :: proc "c" (index: i32) -> f64 {
	context = runtime.default_context()
	return kernels.ALL[index].run()
}

// Moves a thousand objects and asks each where it is.
@(export)
engine :: proc "c" (turn: f32) -> f64 {
	sum: f64
	for o, i in objects {
		clay.object3d_set_position(o, {f32(i), turn, 1})
		sum += f64(clay.object3d_position(o).x)
	}
	return sum
}
