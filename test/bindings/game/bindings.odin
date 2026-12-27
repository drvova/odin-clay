// Sends values of each kind through Clay and back, with the calls of clay/. Each line that it prints must end in "ok".
package bindings

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "../../../clay"

main :: proc() {}

same :: proc(what: string, right: bool) { fmt.println(what, "ok" if right else "WRONG") }
near :: proc(a, b: [3]f32) -> bool { return linalg.length(a - b) < 1e-4 }

seen: int

@(export)
start :: proc "c" () {
	context = runtime.default_context()
	scene := clay.scene()

	group := clay.group_new()
	clay.object3d_set_name(group, "駅 Shibuya 🚉")
	same("text", clay.object3d_name(group) == "駅 Shibuya 🚉")
	clay.object3d_add(scene, group)
	same("parent is one handle", clay.object3d_parent(group).handle == scene.handle)
	same("found", clay.object3d_get_object_by_name(scene, "駅 Shibuya 🚉").handle == group.handle)
	same("not found", clay.object3d_get_object_by_name(scene, "nobody").handle == 0)

	paint := clay.mesh_standard_material_new(&{color = 0xff0000, roughness = 0.25, side = clay.DoubleSide, transparent = true})
	same("options", near(clay.mesh_standard_material_color(paint), {1, 0, 0}) && clay.mesh_standard_material_roughness(paint) == 0.25)
	same("options for the class before", clay.material_side(paint) == clay.DoubleSide && clay.material_transparent(paint))
	same("option left out", clay.mesh_standard_material_metalness(paint) == 0)
	mesh := clay.mesh_new(clay.box_geometry_new(2, 2, 2), paint)
	clay.object3d_add(group, mesh)
	clay.object3d_set_position(group, {1, 2, 3})
	clay.object3d_set_position(mesh, {0, 0, -5})
	turn := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 1, 0})
	clay.object3d_set_quaternion(group, turn)
	back := clay.object3d_quaternion(group)
	same("quaternion", abs(back.y - turn.y) < 1e-6 && abs(back.w - turn.w) < 1e-6 && back.x == 0)
	clay.object3d_update_matrix_world(scene)
	same("filled result", near(clay.object3d_get_world_position(mesh), {-4, 2, 3}))
	placed := clay.object3d_matrix_world(mesh)
	same("matrix", near({placed[0, 3], placed[1, 3], placed[2, 3]}, {-4, 2, 3}))

	same("class", clay.is_mesh(mesh) && !clay.is_mesh(group))
	children := clay.object3d_children(group)
	same("list of objects", len(children) == 1 && children[0].handle == mesh.handle)
	clay.object3d_traverse(scene, proc "contextless" (data: rawptr, object: clay.Object3D) { (^int)(data)^ += 1 }, &seen)
	same("callback", seen >= 3)

	ray := clay.raycaster_new({-4, 2, 20}, {0, 0, -1})
	hits := clay.raycaster_intersect_object(ray, mesh)
	same("list of records", len(hits) > 0 && abs(hits[0].distance - 16) < 1e-3 && hits[0].object.handle == mesh.handle)
	if len(hits) > 0 { same("record in a record", hits[0].face != nil && near(hits[0].face.normal, {-1, 0, 0})) } // as the box itself has it

	corners := [?]f32{0, 0, 0, 1, 0, 0, 0, 1, 0}
	shape := clay.buffer_geometry_new()
	clay.buffer_geometry_set_attribute(shape, "position", clay.buffer_attribute_new(corners[:], 3))
	order := [?]u16{0, 1, 2}
	clay.buffer_geometry_set_index(shape, clay.buffer_attribute_new_u16(order[:], 1))
	kept := clay.buffer_geometry_get_attribute(shape, "position")
	same("numbers", clay.buffer_attribute_count(kept) == 3 && clay.buffer_attribute_array(kept)[3] == 1)
	corners[3] = 7
	same("numbers are copied", clay.buffer_attribute_get_x(kept, 1) == 1)

	path := clay.catmull_rom_curve3_new({{0, 0, 0}, {1, 1, 0}, {2, 0, 0}}, .On)
	same("points", near(clay.catmull_rom_curve3_points(path)[1], {1, 1, 0}) && clay.catmull_rom_curve3_closed(path))
	same("kind", clay.catmull_rom_curve3_curve_type(path) == .Centripetal)

	many := clay.instanced_mesh_new(shape, paint, 2)
	clay.instanced_mesh_set_matrix_at(many, 1, linalg.matrix4_translate_f32({4, 5, 6}))
	same("matrix by pointer", clay.instanced_mesh_get_matrix_at(many, 1)[1, 3] == 5)

	page := clay.the_document()
	button := clay.document_create_element_3(page, "button")
	clay.element_set_class_name(button, "go")
	clay.node_set_text_content(button, "行く")
	clay.node_append_child(clay.document_body(page), button)
	same("page", clay.node_text_content(button) == "行く" && clay.element_class_name(button) == "go")

	uniforms := clay.uniforms_new()
	clay.uniforms_set(uniforms, 0, f32(0.5))
	clay.uniforms_set(uniforms, 0, [3]f32{0, 1, 0})
	glow := clay.shader_new(uniforms, "#define uTime f0\n#define uTint b0\n", "void main() { gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }",
		"uniform float uTime; uniform vec3 uTint; void main() { gl_FragColor = vec4(uTint * uTime, 1.0); }")
	clay.object3d_add(scene, clay.mesh_new(shape, glow))

	clay.object3d_set_numbers(group, {1, 2.5, -3})
	same("numbers on an object", clay.object3d_numbers(group)[1] == 2.5)
	clay.storage_set_text("odin-clay-test", "kept")
	same("storage", clay.storage_text("odin-clay-test") == "kept" && clay.storage_text("odin-clay-none", "else") == "else")

	old := clay.group_new()
	clay.release(old)
	same("handles are used again", clay.group_new().handle == old.handle)
	same("end", true)
}
