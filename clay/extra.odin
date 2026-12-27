package clay

foreign import engine "clay"

// What a generated procedure cannot express, because Clay wants it written out for each program: uniforms of shaders, data on objects, messages
// between server and clients, saved texts, and the graph of an Animator, whose parts are of several kinds. extra.txt carries it out; change both together.

// The uniforms of one or more shaders. A slot is a name in the shader: f0 .. f23 (float), a0 .. a7 (vec2), b0 .. b11 (vec3), c0 .. c7 (vec4),
// m0 .. m3 (mat4), t0 .. t11 (sampler2D) and d0 .. d1 (sampler2D of a DepthTexture, which Clay keeps apart). Materials that share the uniforms see
// each change.
Uniforms :: struct { handle: i32 }
uniforms_new :: #force_inline proc "contextless" () -> Uniforms { return transmute(Uniforms)raw_uniforms_new() }
uniforms_set :: proc { uniforms_set_float, uniforms_set_vec2, uniforms_set_vec3, uniforms_set_vec4, uniforms_set_mat4, uniforms_set_texture, uniforms_set_depth }
uniforms_set_float :: #force_inline proc "contextless" (self: Uniforms, slot: i32, value: f32) { raw_uniforms_set_float(self.handle, slot, value) }
uniforms_set_vec2 :: #force_inline proc "contextless" (self: Uniforms, slot: i32, value: Vec2) { raw_uniforms_set_vec2(self.handle, slot, value) }
uniforms_set_vec3 :: #force_inline proc "contextless" (self: Uniforms, slot: i32, value: Vec3) { raw_uniforms_set_vec3(self.handle, slot, value) }
uniforms_set_vec4 :: #force_inline proc "contextless" (self: Uniforms, slot: i32, value: Vec4) { raw_uniforms_set_vec4(self.handle, slot, value) }
uniforms_set_mat4 :: #force_inline proc "contextless" (self: Uniforms, slot: i32, value: Mat4) { value := value; raw_uniforms_set_mat4(self.handle, slot, &value) }
uniforms_set_texture :: #force_inline proc "contextless" (self: Uniforms, slot: i32, value: Texture) { raw_uniforms_set_texture(self.handle, slot, value.handle) }
uniforms_set_depth :: #force_inline proc "contextless" (self: Uniforms, slot: i32, value: DepthTexture) { raw_uniforms_set_depth(self.handle, slot, value.handle) }

// `names` stands before both shaders and is the place to call the slots something else: "#define uTime f0\n". With `fog` the shaders may include
// the chunks of Three.js for it.
shader_new :: #force_inline proc "contextless" (uniforms: Uniforms, names, vertex, fragment: string, fog := false, vertex_colors := false) -> ShaderMaterial {
	return transmute(ShaderMaterial)raw_shader_new(uniforms.handle, names, vertex, fragment, b32(fog), b32(vertex_colors))
}

// Numbers on an object. Clay sends those that the server sets to the clients with the object.
object3d_set_numbers :: #force_inline proc "contextless" (self: Object3D, numbers: []f32) { raw_object3d_set_numbers(self.handle, numbers) }
object3d_numbers :: #force_inline proc "contextless" (self: Object3D) -> []f32 { return raw_object3d_numbers(self.handle)^ }

// Messages. A channel is a number that the program gives them a meaning by. A `loose` one may be lost or overtaken, and comes sooner.
Message :: struct { channel: i32, player: Player, numbers: []f32, text: string } // player: who sent it, for the server
send_to_server :: #force_inline proc "contextless" (channel: i32, numbers: []f32, text := "", loose := false) { raw_send_to_server(channel, numbers, text, b32(loose)) }
send_to_player :: #force_inline proc "contextless" (player: Player, channel: i32, numbers: []f32, text := "", loose := false) { raw_send_to_player(player.handle, channel, numbers, text, b32(loose)) }
send_to_all :: #force_inline proc "contextless" (channel: i32, numbers: []f32, text := "", loose := false) { raw_send_to_all(channel, numbers, text, b32(loose)) }
listen_to_players :: #force_inline proc "contextless" (heard: proc "contextless" (data: rawptr, message: ^Message), data: rawptr = nil) { raw_listen_to_players(rawptr(heard), data) }
listen_to_server :: #force_inline proc "contextless" (heard: proc "contextless" (data: rawptr, message: ^Message), data: rawptr = nil) { raw_listen_to_server(rawptr(heard), data) }

// The graph of an Animator.
Animator_Graph :: struct {
	parameters: []Animator_Parameter,
	layers:     []Animator_Layer,
	root_bone:  string, // whose movement `animator_consume_root_motion` gives; "": none
	root_moves: [4]bool, // along x, y and z, and around y
}
Animator_Parameter :: struct { name: string, kind: enum i32 { Float, Bool, Trigger }, value: f32 } // value: at first; 1 is true
Animator_Layer :: struct {
	name, initial: string, // initial: a state; "": the first one
	states:        []Animator_State,
	transitions:   []Animator_Transition,
	weight:        Maybe(f32),
	additive:      bool,
	mask:          []Animator_Bone, // the only bones it moves; nil: all
}
// Plays `clip`; or blends `clips` by the place that `parameter`, and with it `parameter_y`, has between theirs.
Animator_State :: struct {
	name, clip:             string,
	once:                   bool, // `clip` does not start again
	parameter, parameter_y: string,
	clips:                  []Animator_Clip,
	speed:                  Maybe(f32),
	speed_parameter:        string,
}
Animator_Bone :: struct { bone: string, alone: bool, position, rotation, scale: Maybe(f32) } // alone: without those that hang from it
Animator_Clip :: struct { clip: string, place: Vec2 }
Animator_Transition :: struct {
	from, to:   string,
	duration:   f32,
	exit_time:  Maybe(f32),
	conditions: []Animator_Condition,
}
Animator_Condition :: struct { parameter: string, test: enum i32 { Equal, Unequal, Above, Below, At_Least, At_Most, Is, Trigger }, value: f32 } // Is: for a Bool, of 1 or 0
#assert(size_of(Animator_Graph) == 28 && size_of(Animator_Layer) == 52 && size_of(Animator_State) == 60 && size_of(Animator_Transition) == 36 && size_of(Animator_Bone) == 36)
animator_new :: #force_inline proc "contextless" (root: Object3D, clips: []AnimationClip, graph: ^Animator_Graph) -> Animator { return transmute(Animator)raw_animator_new(root.handle, clips, graph) }

// Texts and numbers that are kept from one run to the next.
storage_text :: #force_inline proc "contextless" (key: string, fallback := "") -> string { return raw_storage_text(key, fallback)^ }
storage_number :: #force_inline proc "contextless" (key: string, fallback: f64 = 0) -> f64 { return raw_storage_number(key, fallback) }
storage_set_number :: #force_inline proc "contextless" (key: string, value: f64) { raw_storage_set_number(key, value) }
storage_set_text :: #force_inline proc "contextless" (key, value: string) { raw_storage_set_text(key, value) }

@(private, default_calling_convention = "contextless")
foreign engine {
	@(link_name = "uniforms_new") raw_uniforms_new :: proc() -> i32 ---
	@(link_name = "uniforms_set_float") raw_uniforms_set_float :: proc(self, slot: i32, value: f32) ---
	@(link_name = "uniforms_set_vec2") raw_uniforms_set_vec2 :: proc(self, slot: i32, value: Vec2) ---
	@(link_name = "uniforms_set_vec3") raw_uniforms_set_vec3 :: proc(self, slot: i32, value: Vec3) ---
	@(link_name = "uniforms_set_vec4") raw_uniforms_set_vec4 :: proc(self, slot: i32, value: Vec4) ---
	@(link_name = "uniforms_set_mat4") raw_uniforms_set_mat4 :: proc(self, slot: i32, value: rawptr) ---
	@(link_name = "uniforms_set_texture") raw_uniforms_set_texture :: proc(self, slot, value: i32) ---
	@(link_name = "uniforms_set_depth") raw_uniforms_set_depth :: proc(self, slot, value: i32) ---
	@(link_name = "shader_new") raw_shader_new :: proc(uniforms: i32, names, vertex, fragment: string, fog, vertex_colors: b32) -> i32 ---
	@(link_name = "object3d_set_numbers") raw_object3d_set_numbers :: proc(self: i32, numbers: []f32) ---
	@(link_name = "object3d_numbers") raw_object3d_numbers :: proc(self: i32) -> ^[]f32 ---
	@(link_name = "send_to_server") raw_send_to_server :: proc(channel: i32, numbers: []f32, text: string, loose: b32) ---
	@(link_name = "send_to_player") raw_send_to_player :: proc(player, channel: i32, numbers: []f32, text: string, loose: b32) ---
	@(link_name = "send_to_all") raw_send_to_all :: proc(channel: i32, numbers: []f32, text: string, loose: b32) ---
	@(link_name = "listen_to_players") raw_listen_to_players :: proc(heard, data: rawptr) ---
	@(link_name = "listen_to_server") raw_listen_to_server :: proc(heard, data: rawptr) ---
	@(link_name = "animator_new") raw_animator_new :: proc(root: i32, clips: []AnimationClip, graph: ^Animator_Graph) -> i32 ---
	@(link_name = "storage_number") raw_storage_number :: proc(key: string, fallback: f64) -> f64 ---
	@(link_name = "storage_set_number") raw_storage_set_number :: proc(key: string, value: f64) ---
	@(link_name = "storage_text") raw_storage_text :: proc(key, fallback: string) -> ^string ---
	@(link_name = "storage_set_text") raw_storage_set_text :: proc(key, value: string) ---
}
