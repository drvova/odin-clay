package bind

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

Export :: struct { name: string, list: []^Decl }
exports_of :: proc(s: ^Scope, seen: ^map[^Scope]bool, out: ^[dynamic]Export) {
	if s == nil || seen[s] { return }
	seen[s] = true
	for name in s.order {
		kept := make([dynamic]^Decl)
		for d in s.decls[name] { if s.ambient || d.exported || slice.contains(s.exported_aliases[:], name) { append(&kept, d) } }
		if len(kept) > 0 { append(out, Export{name, kept[:]}) }
	}
	for name in s.exported_aliases { if name not_in s.decls { if a, ok := s.aliases[name]; ok { if found := find(scopes[a.from], a.name); found != nil { append(out, Export{name, found}) } } } }
	for star in s.stars { exports_of(scopes[star], seen, out) }
}

// The steps that the program odin-clay takes one at a time, each as a process of its own because the tables here are filled only once. The first of
// `args` is the name of the step.
run :: proc(args: []string) {
	switch {
	case args[0] == "link" && len(args) >= 5: link(args[1], args[2], args[3], args[4:]); return // PROJECT OUTPUT SOURCE LISTS: what the program in PROJECT/OUTPUT calls
	case args[0] == "check" && len(args) >= 4: check(args[1], args[3:], strings.fields(must_read(args[2]))); return // OUTPUT SKIP LISTS: all pieces but those named in SKIP
	case args[0] != "bind" || len(args) != 5: fail("The step", args[0], "wants other arguments")
	}
	// TYPES FOLDER REFUSED RULES: writes api.odin, pieces.txt and missing.txt from Clay's declarations, without the names in the file REFUSED.
	read_rules(args[4])
	read_declarations(args[1])
	folder := args[2]
	// Said aloud, as much would be missing.
	for part in parts { if part.module != "" && !strings.has_suffix(part.module, "/") && module_of(nil, part.module) not_in scopes { fmt.println("clay\\rules.txt has the module", part.module, "but this Clay does not") } }
	for name in strings.fields(must_read(args[3])) { refused[name] = true }
	for name in ([]string{"NONE", "NONE2", "NONE3", "NONE_WHOLE", "Option", "Vec2", "Vec3", "Vec4", "Mat3", "Mat4", "release"}) { used_names[name] = "the package" }

	Listed :: struct { part: Part, module: string, e: Export }
	all: [dynamic]Listed
	for part in parts {
		modules: [dynamic]string
		if strings.has_suffix(part.module, "/") { for name in scopes { if strings.has_prefix(name, part.module) { append(&modules, name) } }; slice.sort(modules[:]) } else { append(&modules, part.module) }
		for module in modules {
			seen := make(map[^Scope]bool)
			found: [dynamic]Export
			exports_of(scopes[module_of(nil, module)], &seen, &found)
			for e in found { if e.name != "default" && !strings.has_prefix(e.name, "__") { append(&all, Listed{part, module, e}) } }
		}
	}
	for l in all { for d in l.e.list { if d not_in public { public[d] = {l.module, l.e.name, l.part.prefix, l.module != "" && d.kind == .Interface && !is_class(l.e.list)} } } }
	// `type RigidBodyDesc = RigidBodyDescValue` shows a class that is not offered itself.
	for l in all { for d in l.e.list { if d.kind == .Alias && len(d.generics) == 0 && d.type.kind == .Name { if c := the_class(lookup(d.type)); c != nil && c not_in public { public[c] = {l.module, l.e.name, l.part.prefix, l.module != "" && c.kind == .Interface && !is_class(family(c))} } } } }

	classes: [dynamic]^Decl
	for l in all {
		for d in l.e.list {
			c := the_class(family(d))
			if d.kind == .Alias && len(d.generics) == 0 && d.type.kind == .Name { c = the_class(lookup(d.type)) }
			if c == nil || slice.contains(classes[:], c) || value_kind(c) != .None || type_name(c) == "" { continue }
			if type_name(c) in used_names {
				// Another part has a class of that name: this one gets the name of its module too, as in PhysicsShape.
				p := public[c]
				p.prefix = identifier(strings.trim_suffix(p.module[strings.last_index_byte(p.module, '/') + 1:], ".js"))
				public[c] = p
				if type_name(c) in used_names { lose(type_name(c), "two classes have this name"); delete_key(&public, c); continue }
			}
			open := false
			for g in c.generics { if g.default == nil && is_class(family(c)) { open = true } }
			if open { lose(type_name(c), "each has a type of its own"); delete_key(&public, c); continue }
			if (is_class(family(c)) || c.kind == .Interface) && !is_event(c) { append(&classes, c); used_names[type_name(c)] = "class" }
		}
	}
	for l in all { for d in l.e.list { if d.kind == .Const { if c := hidden_class(d.type); c != nil && c not_in singles { singles[c] = public[d] } } } }
	bodies: strings.Builder
	done := make(map[^Decl]bool)
	emit_with_parents :: proc(c: ^Decl, classes: []^Decl, done: ^map[^Decl]bool) {
		if done[c] { return }
		done[c] = true
		if p := parent(c); p != nil && type_name(p) != "" { emit_with_parents(p, classes, done) }
		emit_class(c)
	}
	for c in classes { if is_class(family(c)) { emit_with_parents(c, classes[:], &done) } }
	for l in all {
		for d in l.e.list {
			if the_class(family(d)) != nil && the_class(family(d)).kind == .Interface && d.kind == .Const { continue }
			#partial switch d.kind {
			case .Const, .Namespace: emit_const(d)
			case .Function:
				if done[d] { continue } // another module offers it too
				done[d] = true
				p := public[d]
				t := fmt.aprintf("%s%s", p.prefix, p.name)
				own := snake(t) if p.module != "" else fmt.aprintf("the_%s", snake(t))
				for n := 2; (own in used_names); n += 1 { own = fmt.aprintf("%s_%d", snake(t), n) }
				emit_call(own, local_name(p), d.func, nil, nil, t, d.doc, nil, {p} if p.module != "" else nil)
			}
		}
	}
	// Interfaces are written out when somebody turned out to give one.
	for again := true; again; {
		again = false
		for c in classes { if !done[c] { if _, asked := pieces[fmt.tprintf("things_%s", type_name(root(c)))]; asked { again = true; emit_with_parents(c, classes[:], &done) } } }
	}

	offered := 0
	for d in done { if d.kind != .Function { offered += 1 } }
	b := &bodies
	fmt.sbprint(b, HEAD)
	for e in enum_order {
		fmt.sbprintf(b, "%s :: enum i32 {{ ", e.name)
		taken := make(map[string]bool)
		for v, i in e.values { n := identifier(v); for taken[n] { n = fmt.aprintf("%s_", n) }; taken[n] = true; fmt.sbprintf(b, "%s%s", ", " if i > 0 else "", n) }
		fmt.sbprint(b, " }\n")
	}
	for r in record_order {
		if r.bad != "" { continue }
		if r.kinds != nil {
			fmt.sbprintf(b, "%s :: union {{\n", r.name)
			for k in r.kinds { fmt.sbprintf(b, "\t%s,\n", k.name) }
			fmt.sbprintf(b, "}}\n#assert(size_of(%s) == %d && intrinsics.type_union_tag_offset(%s) == %d)\n", r.name, r.size, r.name, kind_place(r))
			continue
		}
		fmt.sbprintf(b, "%s :: struct {{\n", r.name)
		for f in r.fields { fmt.sbprintf(b, "\t%s: %s,\n", f.odin, field_type(f.shape)) }
		fmt.sbprintf(b, "}}\n#assert(size_of(%s) == %d)\n", r.name, r.size)
		for f in r.fields { fmt.sbprintf(b, "#assert(offset_of(%s, %s) == %d)\n", r.name, f.odin, f.offset) }
	}
	fmt.sbprint(b, strings.to_string(odin))
	for w in renamed {
		if w.from in refused { lose(w.from, "a compiler does not take it"); continue }
		if w.from in used_names || w.to not_in used_names { lose(w.from, fmt.aprintf("rules.txt calls it %s now, but %s", w.to, "both are there" if w.from in used_names else "there is none")); continue }
		fmt.sbprintf(b, "%s :: %s // its name before\n", w.from, w.to)
	}
	fmt.sbprintf(b, "\n// Forgets a handle, so that what it stands for can be cleared away. It must not be used after that.\nrelease :: proc {{ %s }}\n", strings.join(released[:], ", "))
	fmt.sbprintf(b, "\n@(private, default_calling_convention = \"contextless\")\nforeign engine {{\n%s}}\n", strings.to_string(raws))
	save(fmt.tprintf("%s/api.odin", folder), strings.to_string(bodies))

	list: strings.Builder
	for p in piece_order {
		fmt.sbprintf(&list, "#piece %s\n", p.name)
		for u in p.uses { fmt.sbprintf(&list, "#use %s %s %s\n", u.module if u.module != "" else "-", u.name, local_name(u)) }
		for n in p.needs { fmt.sbprintf(&list, "#need %s\n", n) }
		fmt.sbprint(&list, p.code)
	}
	save(fmt.tprintf("%s/pieces.txt", folder), strings.to_string(list))
	save(fmt.tprintf("%s/missing.txt", folder), fmt.tprintf("What Clay offers and api.odin does not, and why. Most of it is what Odin has itself.\n\n%s\n\nWhat api.odin offers, but without a part that may be left out.\n\n%s\n", strings.join(missing[:], "\n"), strings.join(partly[:], "\n")))
	fmt.println(offered, "classes,", procedures, "procedures,", len(record_order), "records,", len(enum_order), "enumerations;", len(missing), "left out,", len(partly), "optional parts too")
}

save :: proc(path, text: string) { if problem := os.write_entire_file(path, transmute([]u8)text); problem != nil { fail("Cannot write", path) } }

HEAD :: `// Written by odin-clay from the declarations that Clay ships: all of its API, in Odin. Do not edit.
//
// A class is a handle; an object of a subclass goes wherever one of its class is taken. {} is no object. object3d_position(o) reads a field,
// object3d_set_position(o, v) changes it. Vectors, colours, matrices and plain records go by value. An option that is left out keeps Clay's
// default. Strings, slices and records that the engine gives stay valid until some megabytes more were given: copy what is kept for longer.
// A callback runs without a context and gets the pointer that was passed after it; what is not a number comes to it by pointer.
package clay

import "base:intrinsics"
foreign import engine "clay"

Vec2 :: [2]f32
Vec3 :: [3]f32
Vec4 :: [4]f32
Mat3 :: matrix[3, 3]f32
Mat4 :: matrix[4, 4]f32
Option :: enum i32 { Default, Off, On }

// Stand for what is left out.
NONE :: min(f32)
NONE2 :: Vec2{NONE, NONE}
NONE3 :: Vec3{NONE, NONE, NONE}
NONE_WHOLE :: min(i32)

`
