// The least that shows something: a cube that turns, moves with the arrow keys and changes its colour with a click.
package cube

import "../../../clay"
import "base:runtime"
import "core:fmt"
import "core:math/linalg"

SPEED :: 2 // metres a second
COLOURS := [?][3]f32{{0.75, 0.2, 0.1}, {0.1, 0.45, 0.35}, {0.15, 0.25, 0.7}}

cube: clay.Mesh
paint: clay.MeshStandardMaterial
colour: int
angle: f32

main :: proc() {}

@(export)
start :: proc "c" () {
	context = runtime.default_context()
	scene := clay.scene()
	clay.scene_set_background(scene, {0.35, 0.55, 0.8})
	clay.object3d_add(scene, clay.hemisphere_light_new(0xbfd0ff, 0x6b5a4a, 1))
	sun := clay.directional_light_new(0xfff0dd, 3)
	clay.object3d_set_position(sun, {3, 5, 4})
	clay.object3d_add(scene, sun)

	camera := clay.perspective_camera_new(50, 16.0 / 9, 0.1, 100)
	clay.object3d_set_position(camera, {0, 0, 6})
	clay.object3d_add(scene, camera)
	clay.renderer_set_camera(camera)

	paint = clay.mesh_standard_material_new(&{roughness = 0.5})
	clay.mesh_standard_material_set_color(paint, COLOURS[0])
	cube = clay.mesh_new(clay.box_geometry_new(1, 1, 1), paint)
	clay.object3d_set_name(cube, "cube")
	clay.object3d_add(scene, cube)
}

@(export)
update :: proc "c" (dt: f32) {
	context = runtime.default_context()
	key :: proc(code: clay.KeyboardCode) -> f32 { return 1 if clay.input_keyboard_is_down(code) else 0 }
	at := clay.object3d_position(cube)
	at.xy += {key(.ArrowRight) - key(.ArrowLeft), key(.ArrowUp) - key(.ArrowDown)} * SPEED * dt
	clay.object3d_set_position(cube, at)
	angle += dt
	clay.object3d_set_quaternion(cube, linalg.quaternion_angle_axis_f32(angle, linalg.normalize([3]f32{1, 2, 0})))
	if clay.input_pointer_just_pressed(0) {
		colour = (colour + 1) % len(COLOURS)
		clay.mesh_standard_material_set_color(paint, COLOURS[colour])
		fmt.println("colour", colour)
	}
}
