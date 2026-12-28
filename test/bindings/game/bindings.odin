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
animator: clay.Animator
figure, body, finger: clay.Object3D
steps, unheard_steps: int
faded: bool
frame: int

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

	// The clips "low" and "high" hold the body and the finger on it at 1 and at 3. States, parameters and conditions of every kind lead on.
	file := clay.assets_gltf("assets/figure.glb")
	figure = clay.gltf_object_scene(file)
	clay.object3d_add(scene, figure)
	body, finger = clay.object3d_get_object_by_name(figure, "body"), clay.object3d_get_object_by_name(figure, "finger")
	clips := clay.gltf_object_animations(file)
	clay.set_animation_markers(clips[0], {{name = "step", time = 0.05}})
	animator = clay.animator_new(figure, clips, &{
		parameters = {clay.AnimatorParameterFloat{"speed", 2}, clay.AnimatorParameterBool{name = "up"}, clay.AnimatorParameterTrigger{"go"}, clay.AnimatorParameterFloat{name = "side"}},
		layers = {{
			name = "Base",
			initial_state = "Line",
			mask = &{bones = {{bone = "body"}, {bone = "finger", position = 0}}},
			states = {
				clay.AnimatorStateClip{name = "Low", clip = "low"},
				clay.AnimatorStateBlend1D{name = "Line", blend1d = &{parameter = "speed", clips = {{"low", 1}, {"high", 3}}}},
				clay.AnimatorStateBlend2D{name = "Field", blend2d = &{parameter_x = "speed", parameter_y = "side", clips = {{"high", {0, 0}}, {"low", {9, 0}}, {"low", {0, 9}}}}},
			},
			transitions = {
				{from = "Line", to = "Low", duration = 0, conditions = {clay.AnimatorConditionTrigger{"go"}, clay.AnimatorConditionFloat{"speed", .Greater_Equal, 2}}},
				{from = "Low", to = "Field", duration = 0, conditions = {clay.AnimatorConditionBool{"up", true}, clay.AnimatorConditionFloat{"speed", .Less, 1}}},
			},
		}},
	})
	clay.animator_add_event_listener(animator, .Marker, proc "contextless" (data: rawptr, event: ^clay.AnimationEvent) {
		if marker, ok := event.(clay.AnimationEventMarker); ok && marker.name == "step" { (^int)(data)^ += 1 }
	}, &steps)
	count :: proc "contextless" (data: rawptr, event: ^clay.AnimationEvent) { (^int)(data)^ += 1 }
	clay.animator_add_event_listener(animator, .Marker, count, &unheard_steps)
	clay.animator_remove_event_listener(animator, .Marker, count, &unheard_steps)

	holes := clay.model_profile_holes(clay.model_profile_new({{0, 0}, {9, 0}, {9, 9}, {0, 9}}, {{{1, 1}, {1, 2}, {2, 2}, {2, 1}}, {{5, 5}, {5, 7}, {7, 5}}}))
	same("lists in a list", len(holes) == 2 && len(holes[0]) == 4 && len(holes[1]) == 3 && holes[1][0] == {5, 5})
	follow := clay.cinemachine_follow_new(clay.cinemachine_camera_new())
	clay.cinemachine_tracker_settings_set_angular_damping_mode(clay.cinemachine_follow_tracker_settings(follow), .Quaternion)
	same("settings of a camera", clay.cinemachine_tracker_settings_angular_damping_mode(clay.cinemachine_follow_tracker_settings(follow)) == .Quaternion)
	node := clay.tsl_uniform(2)
	clay.tsl_uniform_node_set_value(node, 5)
	same("node of a shader", clay.tsl_uniform_node_value(node) == 5)
	sky := clay.sky_new(&{turbidity = 7})
	same("some of the settings", clay.sky_turbidity(sky) == 7)
	slider := clay.gui_gui_add_3(clay.gui_gui_new(), &{value = 3}, 0, 10)
	start := clay.gui_number_controller_get_value(slider)
	clay.gui_number_controller_set_value(slider, 7)
	same("slider of a panel", start == 3 && clay.gui_number_controller_get_value(slider) == 7)
	loader := clay.texture_loader_new()
	clay.loader_set_request_header(loader, "Accept", "image/png")
	accept, there := clay.loader_request_header(loader, "Accept")
	_, other := clay.loader_request_header(loader, "Other")
	same("value under a name", there && accept == "image/png" && !other)

	clay.scene_set_background(clay.scene(), {0.25, 0.5, 1})
	background, plain := clay.scene_background(clay.scene())
	same("one of several kinds", plain && near(background, {0.25, 0.5, 1}) && clay.scene_background_texture(clay.scene()).handle == 0)

	block := clay.model_box("block", 1, 1, 1)
	clay.model_paint(block, proc "contextless" (data: rawptr, vertex: ^clay.SurfaceVertex) { vertex.color = {0, 1, 0} })
	painted: [2]int // seen, and as painted
	clay.model_paint(block, proc "contextless" (data: rawptr, vertex: ^clay.SurfaceVertex) {
		painted := (^[2]int)(data)
		painted[0] += 1
		if vertex.color == {0, 1, 0} { painted[1] += 1 }
	}, &painted)
	same("record changed by a callback", painted[0] > 0 && painted[1] == painted[0])
	upper :: proc "contextless" (data: rawptr, face: ^clay.SurfaceFace) -> b32 {
		up := face.normal.y > 0.9
		if up { (^int)(data)^ += 1 }
		return b32(up)
	}
	before, after: int
	clay.model_remove_faces(block, upper, &before)
	clay.model_remove_faces(block, upper, &after)
	same("callback that chooses", before > 0 && after == 0)
	bent := clay.model_conform(clay.model_box("sheet", 1, 1, 0.1), proc "contextless" (data: rawptr, x, y: f32) -> clay.model_Frame { return clay.model_frame_new({x, 5, -y}, {0, 1, 0}, {0, 0, -1}) })
	low, high: f32 = 99, -99
	extent := [2]^f32{&low, &high}
	clay.model_paint(bent, proc "contextless" (data: rawptr, vertex: ^clay.SurfaceVertex) {
		extent := (^[2]^f32)(data)
		extent[0]^, extent[1]^ = min(extent[0]^, vertex.position.y), max(extent[1]^, vertex.position.y)
	}, &extent)
	same("callback that gives an object", low > 4.8 && high < 5.2 && high > low)

	clay.physics_world_create_collider(clay.world(), clay.collider_desc_cuboid(1, 1, 1))
	lines := clay.physics_world_debug_render(clay.world())
	same("large result", len(lines.vertices) > 0 && len(lines.vertices) / 3 == len(lines.colors) / 4)

	numbers := clay.storage_buffer_attribute_new({1, 2, 3, 4}, 1)
	twice := clay.compute_shader_new(&{
		compute_shader = `
layout(local_size_x = 4) in;
layout(std430, binding = 0) buffer Numbers { float numbers[]; };
void main() { numbers[gl_GlobalInvocationID.x] *= 2.0; }`,
		buffers = {{name = "Numbers", value = numbers}},
	})
	clay.renderer_compute(twice, 4)
	same("values under names", clay.compute_shader_id(twice) >= 0)

	glass := clay.shader_material_new(&{
		vertex_shader = "void main() { gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }",
		fragment_shader = "void main() { gl_FragColor = vec4(1.0); }",
		blending = clay.CustomBlending,
		blend_src = clay.OneFactor,
		depth_func = clay.GreaterDepth,
	})
	same("option typed as a field of a class", clay.material_blend_src(glass) == clay.OneFactor && clay.material_depth_func(glass) == clay.GreaterDepth)

	around := clay.cube_camera_new(0.1, 100, clay.web_gl_cube_render_target_new(64))
	clay.cube_camera_update(around, clay.scene())
	mirror := clay.ssr_pass_new(&{scene = clay.scene(), camera = clay.perspective_camera_new(60, 1, 0.1, 100).as_camera, width = 64, height = 64})
	clay.ssr_pass_set_max_distance(mirror, 3)
	same("the only one of its class", clay.ssr_pass_max_distance(mirror) == 3)

	fading := clay.element_animate(clay.document_body(clay.the_document()), {{opacity = "0"}, {opacity = "1"}}, 50)
	clay.animation_finished(fading, proc "contextless" (data: rawptr, value: clay.Animation) { (^bool)(data)^ = true }, &faded)
}

SETTLES :: 4 // frames until a pose shows what was set
@(export)
update :: proc "c" (dt: f32) {
	context = runtime.default_context()
	frame += 1
	height := clay.object3d_position(body).y
	switch frame {
	case SETTLES:
		same("state between two clips", clay.animator_current_state(animator) == "Line" && abs(height - 2) < 1e-3)
		same("bone left out", clay.object3d_position(finger).y == 0)
		clay.animator_set_trigger(animator, "go")
	case 2 * SETTLES:
		same("state of one clip", clay.animator_current_state(animator) == "Low" && abs(height - 1) < 1e-3)
		clay.animator_set_bool(animator, "up", true)
	case 3 * SETTLES:
		same("all conditions are asked", clay.animator_current_state(animator) == "Low")
		clay.animator_set_float(animator, "speed", 0)
	case 4 * SETTLES:
		same("state among clips in a field", clay.animator_current_state(animator) == "Field" && abs(height - 3) < 1e-3)
		same("event of one kind", steps > 0)
		same("listener taken away", unheard_steps == 0)
		same("field that is a promise", faded)
		same("end", true)
	}
}
