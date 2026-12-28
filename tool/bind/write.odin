#+feature dynamic-literals
package bind

import "core:fmt"
import "core:slice"
import "core:strings"

// Writes for each thing Clay offers a procedure in Odin and what carries it out in TypeScript.

// A piece of TypeScript that `link` puts into a program which needs it. In its code the line `#each PARAMETER CALL` stands for a choice between
// all files that the program names, as Clay loads only files whose names are written out.
Piece :: struct { name, code: string, uses: [dynamic]Public, needs: [dynamic]string }
pieces: map[string]^Piece
piece_order: [dynamic]^Piece
current: ^Piece
odin: strings.Builder // the procedures
raws: strings.Builder // what they call
missing: [dynamic]string
refused: map[string]bool // what `clay check` did not take
BARE :: "*" // after a name in refused.txt: not without its optional parameters either
bared: string // the call that is written without them now

piece :: proc(name: string) -> (^Piece, bool) {
	if p, ok := pieces[name]; ok { return p, false }
	p := new(Piece)
	p.name = name
	pieces[name] = p
	append(&piece_order, p)
	return p, true
}
need :: proc(name: string) -> string { if !slice.contains(current.needs[:], name) && current.name != name { append(&current.needs, name) }; return name }
use :: proc(p: Public) { for u in current.uses { if u == p { return } }; append(&current.uses, p) }
// What TypeScript calls it here. A parameter or a piece could have the same name as a function or constant of Clay.
local_name :: proc(p: Public) -> string { return fmt.aprintf("%s%s", "clay_" if p.module != "" && p.name[0] >= 'a' else "", local_type(p)) }
use_class :: proc(d: ^Decl) -> string { use(public[d]); return type_name(d) }
use_math :: proc(name: string) -> string { use({module = "three", name = name}); return name }

table_of :: proc(d: ^Decl) -> string {
	r := root(d)
	name := fmt.aprintf("things_%s", type_name(r))
	if p, fresh := piece(name); fresh {
		before := current
		current = p
		t := use_class(r)
		p.code = fmt.aprintf("const things_%s: (%s | undefined)[] = [undefined];\nconst free_%s: number[] = [];\nconst places_%s = new Map<%s, number>();\n" +
			"function keep_%s(value: %s | undefined | null): number {{\n    if (value === undefined || value === null) {{ return 0; }}\n    const known = places_%s.get(value);\n    if (known !== undefined) {{ return known; }}\n" +
			"    const place = free_%s.pop() ?? things_%s.length;\n    if (place === things_%s.length) {{ things_%s.push(value); }} else {{ things_%s[place] = value; }}\n    places_%s.set(value, place);\n    return place;\n}}\n",
			t, t, t, t, t, t, t, t, t, t, t, t, t, t)
		current = before
	}
	return need(name)
}

enum_named :: proc(name: string) -> ^Enum { for e in enum_order { if e.name == name { return e } }; return nil }
enum_to :: proc(name: string) -> string {
	out := fmt.aprintf("to_%s", name)
	if p, fresh := piece(out); fresh {
		e := enum_named(name)
		b: strings.Builder
		fmt.sbprintf(&b, "function %s(value: number): %s {{\n    switch (value) {{\n", out, e.type_text)
		for v, i in e.values { fmt.sbprintf(&b, "        case %d: return \"%s\";\n", i, v) }
		fmt.sbprintf(&b, "        default: throw new Error(`No %s has the number ${{value}}`);\n    }}\n}}\n", name)
		p.code = strings.to_string(b)
	}
	return need(out)
}
enum_from :: proc(name: string) -> string {
	out := fmt.aprintf("from_%s", name)
	if p, fresh := piece(out); fresh {
		b: strings.Builder
		fmt.sbprintf(&b, "function %s(value: string): number {{\n    switch (value) {{\n", out)
		for v, i in enum_named(name).values { fmt.sbprintf(&b, "        case \"%s\": return %d;\n", v, i) }
		fmt.sbprint(&b, "        default: return -1;\n    }\n}\n")
		p.code = strings.to_string(b)
	}
	return need(out)
}
choice :: proc(s: Shape) -> string {
	clean, _ := strings.replace_all(s.name, " ", "_")
	clean, _ = strings.replace_all(clean, "-", "n")
	out := fmt.aprintf("choice_%s", clean)
	if p, fresh := piece(out); fresh {
		b: strings.Builder
		fmt.sbprintf(&b, "function %s(value: number): %s {{\n    switch (value) {{\n", out, ts_type(s))
		for v in strings.fields(s.name) { fmt.sbprintf(&b, "        case %s: return %s;\n", v, v) }
		fmt.sbprintf(&b, "        default: throw new Error(`${{value}} is none of %s`);\n    }}\n}}\n", s.name)
		p.code = strings.to_string(b)
	}
	return need(out)
}
list_reader :: proc(s: Shape) -> string {
	if s.named { return named_reader(s) }
	e := s.element^
	inmost := e
	for inmost.kind == .List { inmost = inmost.element^ }
	base, _ := strings.replace_all(bare_type(e), "[]", "list_")
	out := fmt.aprintf("list_%s%s", base, "_plain" if inmost.literal else "")
	for a in s.among { other, _ := strings.replace_all(bare_type(a), "[]", "list_"); out = fmt.aprintf("%s_%s", out, other) }
	if p, fresh := piece(out); fresh {
		before := current
		current = p
		size, align := layout(e)
		if e.kind == .Record { size, align = e.record.size, e.record.align }
		value := read(e, fmt.aprintf("at + i * %d", align_up(size, align))) if e.kind != .Record else read_record(e.record, fmt.aprintf("(at + i * %d)", size))
		held := ts_written(e)
		if len(s.among) > 0 {
			kinds: [dynamic]string
			for a in s.among { append(&kinds, ts_written(a)) }
			held = strings.join(kinds[:], " | ")
		}
		p.code = fmt.aprintf("function %s(at: number, count: number): (%s)[] {{\n    const out: (%s)[] = [];\n    for (let i = 0; i < count; i += 1) {{ out.push(%s); }}\n    return out;\n}}\n", out, held, held, value)
		current = before
	}
	return need(out)
}
named_reader :: proc(s: Shape) -> string {
	r := s.element.record
	out := fmt.aprintf("read_%s", r.name)
	if p, fresh := piece(out); fresh {
		before := current
		current = p
		type := fmt.aprintf("Record<string, %s>", ts_written(r.fields[1].shape))
		p.code = fmt.aprintf("function %s(at: number, count: number): %s {{\n    const out: %s = {{}};\n    for (let i = 0; i < count; i += 1) {{ const one = at + i * %d; out[text(I32[one / 4], I32[(one + 4) / 4])] = %s; }}\n    return out;\n}}\n", out, type, type, r.size, read(r.fields[1].shape, fmt.tprintf("one + %d", r.fields[1].offset)))
		current = before
	}
	return need(out)
}
// The name of a type, and that it is needed.
ts_written :: proc(s: Shape) -> string {
	t := ts_type(s)
	#partial switch s.kind {
	case .Class: use_class(s.decl)
	case .List: ts_written(s.element^ if !s.named else s.element.record.fields[1].shape)
	case .Vec2, .Vec3, .Vec4, .Quat, .Euler, .Color, .Mat3, .Mat4: if !s.literal { use_math(t) }
	case .Record: for d, p in public { if local_type(p) == t { _ = d; use(p); break } }
	}
	return t
}

vector :: proc(s: Shape, parts: ..string) -> string {
	if s.literal {
		AXES := [4]string{"x", "y", "z", "w"}
		b: strings.Builder
		for v, i in parts { fmt.sbprintf(&b, "%s%s: %s", "{ " if i == 0 else ", ", AXES[i], v) }
		strings.write_string(&b, " }")
		return strings.to_string(b)
	}
	return fmt.aprintf("new %s(%s)", use_math(ts_type(s)), strings.join(parts, ", "))
}

things :: proc(d: ^Decl, place: string) -> string {
	table := table_of(d)
	if parent(d) == nil { return fmt.aprintf("%s[%s]!", table, place) }
	if public[d].module != "" { return fmt.aprintf("(%s[%s]! as %s)", table, place, use_class(d)) }
	// Clay has no `as` for the classes of the page.
	name := fmt.aprintf("as_%s", type_name(d))
	if p, fresh := piece(name); fresh {
		p.code = fmt.aprintf("function %s(place: number): %s {{\n    const thing = %s[place];\n    if (thing instanceof %s) {{ return thing; }}\n    throw new Error(\"That is no %s\");\n}}\n", name, type_name(d), table, type_name(d), type_name(d))
		append(&p.needs, table)
	}
	return fmt.aprintf("%s(%s)", need(name), place)
}

typed_reader :: proc(name, at, count: string) -> string {
	switch name {
	case "Float32Array": return fmt.aprintf("F32.slice(%s >> 2, (%s >> 2) + %s)", at, at, count)
	case "Float64Array": return fmt.aprintf("F64.slice(%s >> 3, (%s >> 3) + %s)", at, at, count)
	case "Int32Array": return fmt.aprintf("I32.slice(%s >> 2, (%s >> 2) + %s)", at, at, count)
	case "Uint32Array": return fmt.aprintf("U32.slice(%s >> 2, (%s >> 2) + %s)", at, at, count)
	case "Uint16Array": return fmt.aprintf("U16.slice(%s >> 1, (%s >> 1) + %s)", at, at, count)
	case "Int16Array": return fmt.aprintf("I16.slice(%s >> 1, (%s >> 1) + %s)", at, at, count)
	case "Int8Array": return fmt.aprintf("I8.slice(%s, %s + %s)", at, at, count)
	case "Uint8ClampedArray": return fmt.aprintf("new Uint8ClampedArray(U8.slice(%s, %s + %s))", at, at, count)
	}
	return fmt.aprintf("U8.slice(%s, %s + %s)", at, at, count)
}
// A place is divided, not shifted: all are multiples of the size, and Clay is slow in functions with only one or two operators on bits.
floats :: proc(at: string, count: int) -> []string {
	out := make([]string, count)
	for &o, i in out { o = fmt.aprintf("F32[((%s) + %d) / 4]", at, i * 4) }
	return out
}
// Without a list in between, as a program may place hundreds of things a frame. Odin keeps the columns one after another, `set` takes the rows.
matrix_from :: proc(s: Shape, at: string) -> string {
	side := 3 if s.kind == .Mat3 else 4
	out := fmt.aprintf("matrix%d_at", side)
	if p, fresh := piece(out); fresh {
		before := current
		current = p
		parts: [dynamic]string
		for row in 0 ..< side { for column in 0 ..< side { append(&parts, fmt.aprintf("F32[place + %d]", column * side + row)) } }
		p.code = fmt.aprintf("function %s(at: number): %s {{ const place = at / 4; return new %s().set(%s); }}\n", out, ts_type(s), use_math(ts_type(s)), strings.join(parts[:], ", "))
		current = before
	}
	return fmt.aprintf("%s(%s)", need(out), at)
}

// What stands at an address in Odin's memory, as TypeScript has it.
read :: proc(s: Shape, at: string) -> string {
	whole := fmt.aprintf("I32[(%s) / 4]", at)
	more := fmt.aprintf("I32[((%s) + 4) / 4]", at)
	if s.optional {
		inner := s
		empty := "null" if s.null else "undefined"
		inner.optional = false
		size, _ := layout(s)
		if s.kind == .Record { return fmt.aprintf("(%s === 0 ? %s : %s)", whole, empty, read_record(s.record, whole)) }
		if has_nothing(s) { return fmt.aprintf("(%s === 0 ? %s : %s)", more if s.kind == .Text || s.kind == .List || s.kind == .Typed else whole, empty, read(inner, at)) }
		return fmt.aprintf("(U8[(%s) + %d] === 0 ? %s : %s)", at, size, empty, read(inner, at))
	}
	#partial switch s.kind {
	case .Number: return fmt.aprintf("F32[(%s) / 4]", at)
	case .Double: return fmt.aprintf("F64[(%s) / 8]", at)
	case .Integer: return whole
	case .Paint: return fmt.aprintf("(%s >>> 0)", whole)
	case .Bool: return fmt.aprintf("(U8[%s] !== 0)", at)
	case .Text: return fmt.aprintf("text(%s, %s)", whole, more)
	case .Enum: return fmt.aprintf("%s(%s)", enum_to(s.name), whole)
	case .Choice: return fmt.aprintf("%s(%s)", choice(s), whole)
	case .Class: return things(s.decl, whole)
	case .Vec2: return vector(s, ..floats(at, 2))
	case .Vec3, .Euler, .Color: return vector(s, ..floats(at, 3))
	case .Vec4, .Quat: return vector(s, ..floats(at, 4))
	case .Mat3, .Mat4: return matrix_from(s, at)
	case .Record: return read_record(s.record, whole)
	case .List: return fmt.aprintf("%s(%s, %s)", list_reader(s), whole, more)
	case .Typed: return typed_reader(s.name, whole, more)
	case .Callback: return closure(s, whole, more)
	}
	return "undefined"
}
key :: proc(name: string) -> string { for c in transmute([]u8)name { if !is_word(c) { return fmt.aprintf("\"%s\"", name) } }; return name }
read_record :: proc(r: ^Record, at: string) -> string {
	if r.type_text == "" { return write_record(r, at) } // never one with kinds
	// Written in place, a large one makes Clay's compiler fail inside of a condition.
	name := fmt.aprintf("read_%s", r.name)
	if p, fresh := piece(name); fresh {
		before := current
		current = p
		type := ts_written({kind = .Record, record = r})
		if r.kinds == nil { p.code = fmt.aprintf("function %s(at: number): %s {{ return %s; }}\n", name, type, write_record(r, "at")) } else {
			b: strings.Builder
			fmt.sbprintf(&b, "function %s(at: number): %s {{\n    switch (U8[at + %d]) {{\n", name, type, kind_place(r))
			for k, i in r.kinds { fmt.sbprintf(&b, "        case %d: return %s;\n", i + 1, write_record(k, "at")) }
			fmt.sbprintf(&b, "        default: throw new Error(\"The %s is of no kind\");\n    }}\n}}\n", r.name)
			p.code = strings.to_string(b)
		}
		current = before
	}
	return fmt.aprintf("%s(%s)", need(name), at)
}
write_record :: proc(r: ^Record, at: string) -> string {
	if r.kinds != nil { return read_record(r, at) }
	b: strings.Builder
	if r.single.name != "" { use(r.single) }
	strings.write_string(&b, "{ ")
	for m, i in r.fixed { fmt.sbprintf(&b, "%s%s: %s", ", " if i > 0 else "", key(m.name), fmt.tprintf("\"%s\"", m.type.name) if m.type.kind == .Text else m.type.name) }
	for f, i in r.fields { fmt.sbprintf(&b, "%s%s: %s", ", " if i > 0 || len(r.fixed) > 0 else "", key(f.name), read(f.shape, fmt.tprintf("%s + %d", at, f.offset))) }
	strings.write_string(&b, " }")
	return strings.to_string(b)
}

// Puts a value into Odin's memory.
store :: proc(s: Shape, value, at: string, depth := 0) -> string {
	if s.optional && !has_nothing(s) {
		inner := s
		inner.optional = false
		size, _ := layout(s)
		if strings.contains(value, "[") && s.kind > .Choice { return fmt.aprintf("{{ const $one = %s; if ($one === undefined || $one === null) {{ U8[(%s) + %d] = 0; }} else {{ %s U8[(%s) + %d] = 1; }} }}", value, at, size, store(inner, "$one", at, depth), at, size) }
		if s.kind <= .Choice { return fmt.aprintf("{{ const $one = %s; if ($one === %s) {{ U8[(%s) + %d] = 0; }} else {{ %s U8[(%s) + %d] = 1; }} }}", value, "null" if s.null else "undefined", at, size, store(inner, "$one", at, depth), at, size) }
		return fmt.aprintf("if (%s === undefined || %s === null) {{ U8[(%s) + %d] = 0; }} else {{ %s U8[(%s) + %d] = 1; }}", value, value, at, size, store(inner, value, at, depth), at, size)
	}
	put :: proc(view: string, at: string, shift: int, value: string) -> string { return fmt.aprintf("%s[(%s) >> %d] = %s;", view, at, shift, value) }
	#partial switch s.kind {
	case .Number: return put("F32", at, 2, value)
	case .Double: return put("F64", at, 3, value)
	case .Integer, .Choice, .Paint: return put("I32", at, 2, value)
	case .Bool: return fmt.aprintf("U8[%s] = %s ? 1 : 0;", at, value)
	case .Enum: return put("I32", at, 2, fmt.aprintf("%s(%s)", enum_from(s.name), value))
	case .Class: return put("I32", at, 2, keep(s, fmt.aprintf("Array.isArray(%s) ? %s[0] : %s", value, value, value) if s.or_list else value))
	case .Record:
		inner := fmt.aprintf("{{ const start%d = %s(%d); %s I32[(%s) / 4] = start%d; }}", depth, need("room"), s.record.size, store_record(s.record, "$one" if s.optional else value, fmt.aprintf("start%d", depth), depth + 1), at, depth)
		if !s.optional { return inner }
		return fmt.aprintf("{{ const $one = %s; if ($one === undefined || $one === null) {{ I32[(%s) / 4] = 0; }} else {{ %s }} }}", value, at, inner)
	case .Text: return fmt.aprintf("%s(%s%s, %s);", need("put_text"), value, " ?? \"\"" if s.optional else "", at)
	case .Vec2, .Vec3, .Vec4, .Quat, .Euler, .Color:
		b: strings.Builder
		size, _ := layout(s)
		AXES := [4]string{"x", "y", "z", "w"}
		PAINTS := [4]string{"r", "g", "b", "a"}
		for i in 0 ..< size / 4 { fmt.sbprintf(&b, "%sF32[((%s) + %d) / 4] = %s.%s;", " " if i > 0 else "", at, i * 4, value, PAINTS[i] if s.kind == .Color else AXES[i]) }
		return strings.to_string(b)
	case .Mat3, .Mat4: return fmt.aprintf("F32.set(%s.toArray(), (%s) >> 2);", value, at)
	case .Typed:
		element := typed_element(s.name)
		size := 4 if strings.has_suffix(element, "32") else 8 if element == "f64" else 2 if strings.has_suffix(element, "16") else 1
		return fmt.aprintf("{{ const start%d = %s(%s.length * %d); %s.set(%s, start%d / %d); I32[(%s) / 4] = start%d; I32[((%s) + 4) / 4] = %s.length; }}", depth, need("room"), value, size, strings.to_upper(element), value, depth, size, at, depth, at, value)
	case .List:
		e := s.element^
		size, align := layout(e)
		if e.kind == .Record { size = e.record.size }
		size = align_up(size, align)
		// What is optional is named first: Clay follows no check of a field into the loop.
		list := fmt.aprintf("$list%d", depth) if s.optional else value
		one, inside := fmt.aprintf("%s[i%d]", list, depth), fmt.aprintf("start%d + i%d * %d", depth, depth, size)
		put := store_record(e.record, one, inside, depth + 1) if e.kind == .Record else store(e, one, inside, depth + 1)
		whole := fmt.aprintf("{{ const start%d = %s(%s.length * %d); for (let i%d = 0; i%d < %s.length; i%d += 1) {{ %s }} I32[(%s) / 4] = start%d; I32[((%s) + 4) / 4] = %s.length; }}", depth, need("room"), list, size, depth, depth, list, depth, put, at, depth, at, list)
		if !s.optional { return whole }
		return fmt.aprintf("{{ const %s = %s; if (%s === undefined || %s === null) {{ I32[((%s) + 4) / 4] = 0; }} else %s }}", list, value, list, list, at, whole)
	}
	return ""
}
store_record :: proc(r: ^Record, value, at: string, depth := 0) -> string {
	b: strings.Builder
	if r.kinds != nil {
		place := kind_place(r)
		fmt.sbprintf(&b, "U8[(%s) + %d] = 0; switch (%s.%s) {{", at, place, value, r.tag)
		for k, i in r.kinds {
			text := ""
			for m in k.fixed { if m.name == r.tag { text = m.type.name } }
			fmt.sbprintf(&b, " case \"%s\": {{ %s U8[(%s) + %d] = %d; break; }}", text, store_record(k, value, at, depth), at, place, i + 1)
		}
		strings.write_string(&b, " }")
		return strings.to_string(b)
	}
	for f, i in r.fields { fmt.sbprintf(&b, "%s%s", " " if i > 0 else "", store(f.shape, fmt.aprintf("%s.%s", value, f.name), fmt.aprintf("%s + %d", at, f.offset), depth)) }
	return strings.to_string(b)
}
keep :: proc(s: Shape, value: string) -> string { table_of(s.decl); return fmt.aprintf("keep_%s(%s)", type_name(root(s.decl)), value) }

closure :: proc(s: Shape, function, data: string) -> string {
	names, values: [dynamic]string
	before: strings.Builder
	append(&values, function, data)
	for p, i in s.call.params {
		name := fmt.aprintf("a%d", i)
		append(&names, name)
		q := p.shape
		if is_one(q) { append(&values, one(q, name)); continue }
		size, _ := layout(q)
		if q.kind == .Record { size = q.record.size }
		if q.optional { fmt.sbprintf(&before, "const at%d = %s === undefined || %s === null ? 0 : %s(%d); if (%s !== undefined && %s !== null) {{ ", i, name, name, need("room"), size, name, name) } else { fmt.sbprintf(&before, "const at%d = %s(%d); ", i, need("room"), size) }
		r := q
		r.optional = false
		strings.write_string(&before, store_record(q.record, name, fmt.aprintf("at%d", i)) if q.kind == .Record else store(r, fmt.aprintf(q.said, name) if q.said != "" else name, fmt.aprintf("at%d", i)))
		strings.write_string(&before, " } " if q.optional else " ")
		append(&values, fmt.aprintf("at%d", i))
	}
	gives := s.call.gives.kind
	table := fmt.aprintf("call_%s_%s", "n" if gives != .Void else "", strings.repeat("n", len(values) - 1))
	need(fmt.aprintf("runtime:%s", table))
	call := fmt.aprintf("%s(%s)", table, strings.join(values[:], ", "))
	// An event is there for its callback only.
	if gives == .Void {
		for p, i in s.call.params {
			if p.shape.kind != .Class { continue }
			r := root(p.shape.decl)
			if !strings.has_suffix(type_name(r), "Event") { continue }
			release_piece(r)
			call = fmt.aprintf("const $event = %s; %s", values[i + 2], strings.concatenate({table, "(", strings.join(values[:i + 2], ", "), ", $event", ", " if i + 3 < len(values) else "", strings.join(values[i + 3:], ", "), "); ", need(fmt.aprintf("release_%s", snake(type_name(r)))), "($event)"}))
			break
		}
	}
	result := "void"
	#partial switch gives {
	case .Void:
		call = fmt.aprintf("%s;", call)
		for p, i in s.call.params {
			if p.shape.kind != .Record || !p.shape.record.written || p.shape.optional { continue }
			for f in p.shape.record.fields { if f.mutable { call = fmt.aprintf("%s %s.%s = %s;", call, names[i], f.name, read(f.shape, fmt.aprintf("at%d + %d", i, f.offset))) } }
		}
	case .Class:
		use_class(s.call.gives.decl)
		call, result = fmt.aprintf("return %s;", things(s.call.gives.decl, call)), type_name(s.call.gives.decl)
	case .Bool: call, result = fmt.aprintf("return %s !== 0;", call), "boolean"
	case .Number: call, result = fmt.aprintf("return %s;", call), "number"
	}
	if s.unheard { return fmt.aprintf("(%s): %s => {{ if (%s !== 0) {{ %s%s }} }}", strings.join(names[:], ", "), result, function, strings.to_string(before), call) }
	return fmt.aprintf("(%s): %s => {{ %s%s }}", strings.join(names[:], ", "), result, strings.to_string(before), call)
}

// The listener made before for this function and data, or a new one.
heard :: proc(s: Shape, function, made: string) -> string {
	name := fmt.aprintf("heard_%s", s.heard)
	if p, fresh := piece(name); fresh {
		type := s.heard_as
		if type == "" {
			// Written out: naming the function would count as a use of it, and Clay's compiler wants no such use on the other side.
			before := current
			current = p
			params: [dynamic]string
			for q, i in s.call.params { append(&params, fmt.aprintf("a%d: %s", i, ts_written(q.shape))) }
			type = fmt.aprintf("(%s) => void", strings.join(params[:], ", "))
			current = before
		} else { append(&p.uses, ..current.uses[:]) }
		p.code = fmt.aprintf(`type Of_%s = %s;
const all_%s = new Map<number, Of_%s>();
function %s(which: number, listener: Of_%s): Of_%s {{
    const known = all_%s.get(which);
    if (known !== undefined) {{ return known; }}
    all_%s.set(which, listener);
    return listener;
}}
`, name, type, name, name, name, name, name, name, name)
	}
	return fmt.aprintf("%s(%s * 4294967296 + %s_data, %s)", need(name), function, function, made)
}

// Whether a value passes as one number, and how.
is_one :: proc(s: Shape) -> bool {
	#partial switch s.kind {
	case .Number, .Double, .Integer, .Choice, .Paint, .Bool, .Enum: return true
	case .Class: return parent(s.decl) == nil
	}
	return false
}
one :: proc(s: Shape, value: string) -> string {
	#partial switch s.kind {
	case .Class: return keep(s, value)
	case .Bool: return fmt.aprintf("(%s === undefined || %s === null ? 0 : %s ? 2 : 1)", value, value, value) if s.optional else fmt.aprintf("(%s ? 1 : 0)", value)
	case .Enum: return fmt.aprintf("(%s === undefined || %s === null ? NONE_WHOLE : %s(%s))", value, value, enum_from(s.name), value) if s.optional else fmt.aprintf("%s(%s)", enum_from(s.name), value)
	case .Number, .Double: return fmt.aprintf("(%s ?? NONE)", value) if s.optional else value
	}
	return fmt.aprintf("(%s ?? NONE_WHOLE)", value) if s.optional else value
}

// A parameter: how Odin declares it, what it passes on, and what TypeScript makes of that; `sure` where it is known to be given; `parts`: the
// numbers of a vector.
Passed :: struct { odin, value, before: string, raw, given: [dynamic]string, ts, sure, parts: string }
pass :: proc(f: Field) -> Passed {
	s, n := f.shape, f.odin
	out: Passed
	number :: proc(out: ^Passed, name, type, value: string) { append(&out.raw, fmt.aprintf("%s: %s", name, type)); append(&out.given, value) }
	t := bare_type(s)
	empty := "null" if s.null else "undefined"
	fallback := ""
	#partial switch s.kind {
	case .Number, .Double:
		number(&out, n, t, n)
		out.ts, fallback = n, "NONE"
		if s.kind == .Double { fallback = "f64(NONE)" }
		if s.optional { out.ts = fmt.aprintf("(%s === NONE ? %s : %s)", n, empty, n) }
	case .Integer, .Choice, .Enum:
		number(&out, n, t, n)
		out.ts = n if s.kind == .Integer else fmt.aprintf("%s(%s)", choice(s) if s.kind == .Choice else enum_to(s.name), n)
		fallback = "NONE_WHOLE" if s.kind != .Enum else fmt.aprintf("%s(NONE_WHOLE)", t)
		if s.optional { out.ts = fmt.aprintf("(%s === NONE_WHOLE ? %s : %s)", n, empty, out.ts) }
	case .Paint:
		number(&out, n, t, n)
		out.ts, fallback = fmt.aprintf("(%s >>> 0)", n), "max(u32)"
		if s.optional { out.ts = fmt.aprintf("(%s === -1 ? %s : %s)", n, empty, out.ts) }
	case .Bool:
		if s.optional { t = "Option" }
		number(&out, n, "b32" if !s.optional else t, fmt.aprintf("b32(%s)", n) if !s.optional else n)
		out.ts, fallback = fmt.aprintf("%s !== 0", n), ".Default"
		if s.optional { out.ts = fmt.aprintf("(%s === 0 ? %s : %s === 2)", n, empty, n) }
	case .Text:
		number(&out, n, "string", n)
		out.ts, fallback = fmt.aprintf("text(%s, %s_count)", n, n), "\"\""
		if s.optional { out.ts = fmt.aprintf("(%s_count === 0 ? %s : %s)", n, empty, out.ts) }
	case .Class:
		number(&out, n, "i32", fmt.aprintf("transmute(i32)%s", n))
		out.ts, fallback = things(s.decl, n), "{}"
		if s.optional { out.ts = fmt.aprintf("(%s === 0 ? %s : %s)", n, empty, out.ts) }
	case .Vec2, .Vec3, .Euler, .Color:
		number(&out, n, t, n)
		fallback = "NONE2" if s.kind == .Vec2 else "NONE3"
		out.ts = vector(s, fmt.aprintf("%s_x", n), fmt.aprintf("%s_y", n)) if s.kind == .Vec2 else vector(s, fmt.aprintf("%s_x", n), fmt.aprintf("%s_y", n), fmt.aprintf("%s_z", n))
		out.parts = fmt.aprintf("%s_x, %s_y", n, n) if s.kind == .Vec2 else fmt.aprintf("%s_x, %s_y, %s_z", n, n, n)
		if s.optional { out.ts = fmt.aprintf("(%s_x === NONE ? %s : %s)", n, empty, out.ts) }
	case .Vec4, .Quat:
		if s.optional {
			t, fallback = fmt.aprintf("^%s", t), "nil"
			number(&out, n, "rawptr", n)
			r := s
			r.optional = false
			out.ts = fmt.aprintf("(%s === 0 ? %s : %s)", n, empty, read(r, n))
		} else {
			number(&out, n, t, n)
			out.ts = vector(s, fmt.aprintf("%s_x", n), fmt.aprintf("%s_y", n), fmt.aprintf("%s_z", n), fmt.aprintf("%s_w", n))
			out.parts = fmt.aprintf("%s_x, %s_y, %s_z, %s_w", n, n, n, n)
		}
	case .Mat3, .Mat4:
		if s.optional { t, fallback = fmt.aprintf("^%s", t), "nil"; number(&out, n, "rawptr", n) } else { out.before = fmt.aprintf("%s := %s; ", n, n); number(&out, n, "rawptr", fmt.aprintf("&%s", n)) }
		out.ts = matrix_from(s, n)
		if s.optional { out.ts = fmt.aprintf("(%s === 0 ? %s : %s)", n, empty, out.ts) }
	case .Record:
		t = fmt.aprintf("^%s", t)
		number(&out, n, "rawptr", n)
		out.ts, fallback = read_record(s.record, n), "nil"
		// Written in the call, for Clay's own functions may be stricter than their declarations say, and then take a record only like this.
		out.sure = write_record(s.record, n)
		if s.optional { out.ts = fmt.aprintf("(%s === 0 ? %s : %s)", n, empty, out.ts) }
	case .List, .Typed:
		number(&out, n, t, n)
		out.ts = fmt.aprintf("%s(%s, %s_count)", list_reader(s), n, n) if s.kind == .List else typed_reader(s.name, n, fmt.aprintf("%s_count", n))
		fallback = "nil"
		if s.optional { out.ts = fmt.aprintf("(%s_count === 0 ? %s : %s)", n, empty, out.ts) }
	case .Callback:
		number(&out, n, "rawptr", fmt.aprintf("rawptr(%s)", n))
		number(&out, fmt.aprintf("%s_data", n), "rawptr", fmt.aprintf("%s_data", n))
		out.ts, fallback = closure(s, n, fmt.aprintf("%s_data", n)), "nil"
		if s.heard != "" { out.ts = heard(s, n, out.ts) }
		if s.optional { out.ts = fmt.aprintf("(%s === 0 ? %s : %s)", n, empty, out.ts) }
		out.odin = fmt.aprintf("%s: %s%s, %s_data: rawptr = nil", n, t, " = nil" if s.optional || s.unheard else "", n)
		return out
	}
	out.odin = fmt.aprintf("%s: %s", n, t)
	if s.optional { out.odin = fmt.aprintf("%s = %s", out.odin, fallback) }
	return out
}
// The names under which TypeScript gets what Odin passed.
ts_params :: proc(f: Field) -> []string {
	n := f.odin
	named :: proc(n: string, ends: ..string) -> []string { out := make([]string, len(ends)); for e, i in ends { out[i] = fmt.aprintf("%s%s: number", n, e) }; return out }
	#partial switch f.shape.kind {
	case .Text, .List, .Typed: return named(n, "", "_count")
	case .Vec2: return named(n, "_x", "_y")
	case .Vec3, .Euler, .Color: return named(n, "_x", "_y", "_z")
	case .Vec4, .Quat: if !f.shape.optional { return named(n, "_x", "_y", "_z", "_w") }
	case .Callback: return named(n, "", "_data")
	}
	return named(n, "")
}

// What is true in TypeScript when Odin passed something.
given :: proc(f: Field) -> string {
	#partial switch f.shape.kind {
	case .Number, .Double: return fmt.aprintf("%s !== NONE", f.odin)
	case .Integer, .Choice, .Enum: return fmt.aprintf("%s !== NONE_WHOLE", f.odin)
	case .Paint: return fmt.aprintf("%s !== -1", f.odin)
	case .Vec2, .Vec3, .Euler, .Color: return fmt.aprintf("%s_x !== NONE", f.odin)
	case .Text, .List, .Typed: return fmt.aprintf("%s_count !== 0", f.odin)
	}
	return fmt.aprintf("%s !== 0", f.odin)
}

kind_name :: proc(s: Shape) -> string {
	#partial switch s.kind {
	case .Number, .Integer, .Double, .Choice: return "number"
	case .Paint: return "hex"
	case .Text: return "text"
	case .Class: return snake(type_name(s.decl))
	case .Vec2, .Vec3, .Vec4: return "vector"
	case .Color: return "color"
	case .Quat: return "quaternion"
	case .Euler: return "euler"
	case .Mat3, .Mat4: return "matrix"
	case .Record: return "record"
	case .List: return "list"
	case .Typed: return typed_element(s.name) if s.name != "Uint8ClampedArray" else "clamped"
	case .Enum: return "kind"
	case .Bool: return "bool"
	}
	return "call"
}

// A call for when the parameter was given. Clay takes no optional number that turns out to be undefined, so what is left out at the end must not
// be in the call at all.
Longer :: struct { param: int, call: string }

// One procedure. In `call` the marks $0, $1 ... stand for the parameters; `gives` is what the call results in. What gives nothing may be a statement.
emit :: proc(name: string, params: []Field, call: string, gives: Shape, doc := "", uses: []Public = nil, files := false, longer: []Longer = nil) {
	for p, i in params {
		if len(p.shape.others) == 0 { continue }
		all := make([dynamic]Shape)
		first := p.shape
		first.others = nil
		append(&all, first)
		append(&all, ..p.shape.others)
		for s, k in all {
			copy := slice.clone(params)
			copy[i].shape = s
			// Leaving it out is for the first. Clay's compiler fails when a condition decides between nothing and another kind than the first.
			copy[i].shape.optional = p.shape.optional && k == 0
			copy[i].shape.null = p.shape.null
			copy[i].shape.others = nil
			emit(name if k == 0 else fmt.aprintf("%s_%s", name, kind_name(s)), copy, call, gives, doc, uses, files, longer)
		}
		return
	}
	// The same is met again where a declaration is spread over files, or where a class has both a method setX and a property x. What something
	// else has by that name gets a number.
	name := name
	owner := call[:max(strings.index_byte(call, '.'), 0)]
	for n, own := 2, name; (name in used_names); n += 1 {
		if used_names[name] == owner { return }
		name = fmt.aprintf("%s_%d", own, n)
	}
	if name in refused && name != bared { append(&missing, fmt.aprintf("%s: a compiler does not take it", name)); return }
	used_names[name] = owner
	procedures += 1
	p, _ := piece(name)
	current = p
	append(&p.uses, ..uses)

	declared, passed, raw, ts: [dynamic]string
	before: strings.Builder
	text := call
	more, conditions := make([]string, len(longer)), make([]string, len(longer))
	for l, i in longer { more[i] = l.call }
	taken := make(map[string]int)
	for q, i in params {
		f := q
		taken[f.odin] += 1
		if taken[f.odin] > 1 { f.odin = fmt.aprintf("%s%d", f.odin, taken[f.odin]) }
		v := pass(f)
		append(&declared, v.odin)
		strings.write_string(&before, v.before)
		append(&raw, ..v.raw[:])
		append(&passed, ..v.given[:])
		append(&ts, ..ts_params(f))
		mark := fmt.aprintf("$%d$", i)
		text, _ = strings.replace_all(text, fmt.tprintf("...%s", mark), v.parts)
		text, _ = strings.replace_all(text, mark, v.ts)
		for &l, k in more { l, _ = strings.replace_all(l, mark, v.sure if longer[k].param == i && v.sure != "" else v.ts); if longer[k].param == i { conditions[k] = given(f) } }
	}
	code: strings.Builder
	shortest := text
	text = "$CALL$"
	result, returned := "void", ""
	raw_result, odin_result, wrap := "", "", ""
	raw_call := fmt.aprintf("raw_%s(%s)", name, strings.join(passed[:], ", "))
	g := gives
	value := "$got"
	if g.or_list { value = "$first" }
	switch {
	case g.kind == .Void || g.kind == .None: returned = fmt.aprintf("%s;", text); wrap = raw_call
	case is_one(g) || g.kind == .Class:
		result = "number"
		needs_name := g.optional || g.or_list
		if needs_name { returned = fmt.aprintf("const $got = %s;%s return %s;", text, " const $first = Array.isArray($got) ? $got[0] : $got;" if g.or_list else "", one(g, value) if g.kind != .Class else keep(g, value)) } else { returned = fmt.aprintf("return %s;", one(g, text) if g.kind != .Class else keep(g, text)) }
		t := bare_type(g)
		raw_result = fmt.aprintf(" -> %s", "i32" if g.kind == .Class else "b32" if g.kind == .Bool && !g.optional else "i32" if g.kind == .Bool else t)
		switch {
		case g.kind == .Class: odin_result, wrap = fmt.aprintf(" -> %s", t), fmt.aprintf("return transmute(%s)%s", t, raw_call)
		case g.kind == .Bool && !g.optional: odin_result, wrap = " -> bool", fmt.aprintf("return bool(%s)", raw_call)
		case g.kind == .Bool: odin_result, wrap = " -> Option", fmt.aprintf("return Option(%s)", raw_call)
		case g.optional: odin_result, wrap = fmt.aprintf(" -> (value: %s, ok: bool) #optional_ok", t), fmt.aprintf("got := %s; return got, got != %s", raw_call, "NONE" if g.kind == .Number else "f64(NONE)" if g.kind == .Double else fmt.aprintf("%s(NONE_WHOLE)", t))
		case: odin_result, wrap = fmt.aprintf(" -> %s", t), fmt.aprintf("return %s", raw_call)
		}
	case:
		result = "number"
		inner := g
		inner.optional = false
		size, _ := layout(g)
		if g.kind == .Record { size = g.record.size }
		put := store_record(g.record, "$got", "$out") if g.kind == .Record else store(inner, "$got", "$out")
		returned = fmt.aprintf("const $got = %s;%s const $out = %s; %s return $out;", text, " if ($got === undefined || $got === null) { return 0; }" if g.optional else "", need("ANSWER") if size <= ANSWER_SIZE else fmt.aprintf("%s(%d)", need("room"), size), put)
		t := bare_type(g)
		raw_result = fmt.aprintf(" -> ^%s", t)
		if g.optional { odin_result, wrap = fmt.aprintf(" -> (value: %s, ok: bool) #optional_ok", t), fmt.aprintf("got := %s; if got == nil {{ return }}; return got^, true", raw_call) } else { odin_result, wrap = fmt.aprintf(" -> %s", t), fmt.aprintf("return %s^", raw_call) }
	}
	body, _ := strings.replace(returned, "$CALL$", shortest, 1)
	#reverse for l, i in more {
		long, _ := strings.replace(returned, "$CALL$", l, 1)
		body = fmt.aprintf("if (%s) {{ %s%s }} %s", conditions[i], long, " return;" if result == "void" else "", body)
	}
	if files {
		if result == "void" { body = fmt.aprintf("%s return;", body) }
		first := ""
		#reverse for q in params { if q.shape.kind == .Text { first = q.odin } }
		fmt.sbprintf(&code, "function %s(%s): %s {{\n    const $name = text(%s, %s_count);\n#each %s %s\n}}\n", name, strings.join(ts[:], ", "), result, first, first, first, body)
	} else { fmt.sbprintf(&code, "function %s(%s): %s {{ %s }}\n", name, strings.join(ts[:], ", "), result, body) }
	p.code = strings.to_string(code)
	if doc != "" { fmt.sbprintf(&odin, "// %s\n", strings.trim_space(strings.trim_suffix(strings.trim_prefix(doc, "/**"), "*/"))) }
	fmt.sbprintf(&odin, "%s :: #force_inline proc \"contextless\" (%s)%s {{ %s%s }}\n", name, strings.join(declared[:], ", "), odin_result, strings.to_string(before), wrap)
	fmt.sbprintf(&raws, "\t@(link_name = \"%s\") raw_%s :: proc(%s)%s ---\n", name, name, strings.join(raw[:], ", "), raw_result)
}

lose :: proc(name, why: string) { append(&missing, fmt.aprintf("%s: %s", name, why)) }
// `name` is there, but not all that may be given to it.
lose_part :: proc(name, part: string, s: Shape, t: ^Type) { if s.kind != .Void { append(&partly, fmt.aprintf("%s: %s is %s", name, part, describe(t))) } }
partly: [dynamic]string

describe :: proc(t: ^Type) -> string {
	if t == nil { return "no type" }
	if t.kind == .Other && t.name != "" { return t.name }
	#partial switch t.kind {
	case .Name: return t.name
	case .Union, .Array: b := make([dynamic]string); for a in t.args { append(&b, describe(a)) }; return strings.join(b[:], " | ") if t.kind == .Union else fmt.aprintf("%s[]", strings.join(b[:], ""))
	case .Func: return "a function"
	case .Object: return "a record"
	case .Other: return "a computed type"
	}
	return t.name
}

// A function, method or constructor. `target`: how TypeScript names it, with $0$ for the object if it belongs to one.
// `field`: the target is no function but has what `f` gives.
emit_call :: proc(name, target: string, f: ^Func, self: ^Decl, env: map[string]^Type, hint, doc: string, made: ^Decl = nil, uses: []Public = nil, files := false, field := false) {
	p := Place{env = make(map[string]^Type), self = self, hint = hint}
	for k, v in env { p.env[k] = v }
	for g in f.generics { p.env[g.name] = g.default if g.default != nil else g.limit }
	params: [dynamic]Field
	if strings.contains(target, "$0$") { append(&params, Field{name = "self", odin = "self", shape = class_shape(self)}) }
	// What a compiler does not take may do without what can be left out.
	bare := name in refused && fmt.tprintf("%s%s", name, BARE) not_in refused
	defer bared = ""
	gives: Shape
	p.out, p.name = true, target[strings.last_index_byte(target, '.') + 1:]
	short := p.name
	if made != nil { gives = class_shape(made) } else { gives = shape(f.gives, p) }
	target, uses := target, uses
	promise := made == nil && f.gives != nil && f.gives.kind == .Name && f.gives.name == "Promise"
	either := gives.either
	if gives.kind == .None && len(either) == 0 && f.gives != nil && made == nil && !promise {
		gives = {kind = .Void} // its effect may still be wanted
		if len(f.params) == 0 { lose(name, fmt.tprint("it gives", describe(f.gives))); return }
	}
	// What gives its own object back does so for chains of calls, which Odin does not write.
	if gives.kind == .Class && gives.decl == self && made == nil && !strings.has_prefix(short, "clone") && !strings.has_prefix(short, "get") && !strings.has_prefix(short, "find") && !strings.has_prefix(short, "create") { gives = {kind = .Void} }
	args: [dynamic]string
	may_miss: [dynamic]int
	p.out = false
	for a, i in f.params {
		p.name, p.hint = a.name, fmt.aprintf("%s%s", hint, identifier(a.name))
		t := a.type
		if a.rest && t.kind == .Array { t = t.args[0] }
		if t.kind == .Text && i > 0 && f.params[i - 1].type.kind == .Object && len(f.params[i - 1].type.members) == 1 && f.params[i - 1].type.members[0].name == t.name { append(&args, fmt.aprintf("\"%s\"", t.name)); continue } // the only field of the record before it
		s := shape(t, p)
		s.optional ||= a.optional
		if c := hidden_class(t); c != nil { if single, ok := singles[c]; ok { append(&args, local_name(single)); uses = with(uses, single); continue } }
		value := !s.literal && (s.kind >= .Vec2 && s.kind <= .Mat4)
		// What fills an object it is given fills a new one, which is the result.
		if value && !a.rest && i == len(f.params) - 1 && (a.name == "target" || strings.has_prefix(a.name, "optionalTarget") || (gives.kind == .Void && strings.has_prefix(short, "get"))) {
			class := use_name(s)
			append(&args, fmt.aprintf("new %s()", class))
			if gives.kind == .Void { gives = s; gives.optional = false; emit(name, params[:], fmt.aprintf("((): %s => {{ const $target = new %s(); %s(%s); return $target; }})()", class, class, target, strings.concatenate({strings.join(args[:len(args) - 1], ", "), ", " if len(args) > 1 else "", "$target"})), gives, doc, with(uses, {module = "three", name = class}), files); return }
			emit(name, params[:], fmt.aprintf("%s(%s)", target, strings.join(args[:], ", ")), gives, doc, with(uses, {module = "three", name = class}), files)
			return
		}
		if s.optional && a.name == "target" { append(&args, "undefined"); continue }
		if s.kind == .Callback && strings.has_suffix(short, "Listener") {
			// Clay knows a listener by its function, so adding and removing have to give the same one.
			for act in ([]string{"_add_", "_remove_", "_has_"}) { if strings.contains(name, act) { s.heard, _ = strings.replace(name, act, "_", 1) } }
			if strings.has_prefix(target, "$0$.") && strings.count(target, ".") == 1 {
				s.heard_as = fmt.aprintf("Parameters<%s[\"%s\"]>[%d]", type_name(self), short, i)
				uses = with(uses, public[self])
			} else { for q in s.call.params { if ts_type(q.shape) == "" { lose(name, "its listener has a type without a name"); return } } }
		}
		if bare && a.optional && s.kind != .None && s.kind != .Void { append(&args, "undefined"); lose_part(name, a.name, s, a.type); bared = name; continue }
		if s.kind == .None || s.kind == .Void {
			if a.optional { append(&args, "undefined"); lose_part(name, a.name, s, a.type); continue }
			if a.rest { lose_part(name, a.name, s, a.type); continue }
			lose(name, fmt.tprint(a.name, "is", describe(a.type)))
			return
		}
		append(&args, fmt.aprintf("$%d$", len(params)))
		if a.optional { append(&may_miss, len(params)) }
		append(&params, Field{name = a.name, odin = odin_name(a.name), shape = s})
	}
	longer: [dynamic]Longer
	for len(args) > 0 {
		last := args[len(args) - 1]
		if last != "undefined" {
			param := -1
			for i in may_miss { if last == fmt.tprintf("$%d$", i) { param = i } }
			if param < 0 { break }
			append(&longer, Longer{param, strings.join(args[:], ", ")})
		}
		pop(&args)
	}
	if promise {
		// `done` is called when the promise is kept.
		result := Param{name = "value", type = f.gives.args[0]}
		done := Func{gives = plain(.Name, "void")}
		p.hint, p.name = fmt.aprintf("%sDone", hint), "value"
		p.out = true
		got := shape(f.gives.args[0], p)
		if got.kind != .None && got.kind != .Void { done.params = slice.clone([]Param{result}) }
		s := call_shape(&done, p)
		s.unheard = true
		call := target if field else fmt.aprintf("%s(%s)", target, strings.join(args[:], ", "))
		append(&params, Field{name = "done", odin = "done", shape = s})
		for &l in longer { l.call = fmt.aprintf("void %s(%s).then($%d$)", target, l.call, len(params) - 1) }
		emit(name, params[:], fmt.aprintf("void %s.then($%d$)", call, len(params) - 1), {kind = .Void}, doc, uses, files, longer[:])
		return
	}
	for &l in longer { l.call = fmt.aprintf("%s(%s)", target, l.call) }
	if len(either) > 0 {
		if !emit_either(name, params[:], fmt.aprintf("%s(%s)", target, strings.join(args[:], ", ")), either, doc, uses) { lose(name, fmt.tprint("it gives", describe(f.gives))) }
		return
	}
	emit(name, params[:], fmt.aprintf("%s(%s)", target, strings.join(args[:], ", ")), gives, doc, uses, files, longer[:])
}
use_name :: proc(s: Shape) -> string { t := s; t.literal = false; return ts_type(t) }
with :: proc(uses: []Public, more: Public) -> []Public { out := make([dynamic]Public); append(&out, ..uses); append(&out, more); return out[:] }

// `target` as above; `path`: what stands before the dot.
emit_member :: proc(m: Member, name, path: string, self: ^Decl, env: map[string]^Type, hint: string, uses: []Public, settable: bool, depth := 0) {
	target := fmt.aprintf("%s.%s", path, m.name)
	own := fmt.aprintf("%s_%s", name, snake(m.name))
	switch m.kind {
	case .New:
	case .Method:
		files := len(m.func.params) > 0 && m.func.params[0].type.kind == .Name && m.func.params[0].type.name == "string" && (path == "clay_assets" || (self != nil && strings.has_suffix(self.name, "Loader") && strings.has_prefix(m.name, "load")))
		list := own
		for n := 2; (list in used_names); n += 1 { list = fmt.aprintf("%s_%d", own, n) } // another way to call the same
		emit_call(list, target, m.func, self, env, fmt.aprintf("%s%s", hint, identifier(m.name)), m.doc, nil, uses, files)
	case .Property, .Getter, .Setter:
		p := Place{env = env, self = self, hint = fmt.aprintf("%s%s", hint, identifier(m.name)), name = m.name, out = true}
		if m.type != nil && m.type.kind == .Func && m.readonly || (m.type != nil && m.type.kind == .Func && self == nil) { emit_call(own, target, m.type.func, self, env, p.hint, m.doc, nil, uses); return }
		if t := m.type; t != nil && t.kind == .Name && t.name == "Promise" && len(t.args) == 1 { waits := Func{gives = t}; emit_call(own, target, &waits, self, env, p.hint, m.doc, nil, uses, field = true); return }
		if m.type != nil && m.type.kind == .Object && depth < 4 && m.kind == .Property {
			calls := false
			for i in m.type.members { if i.kind == .Method { calls = true } }
			if calls || (self == nil && m.readonly) { for i in m.type.members { if !i.hidden { emit_member(i, own, target, self, env, p.hint, uses, false, depth + 1) } }; return }
		}
		if c := hidden_class(m.type); c != nil && c not_in singles && depth < 3 && (m.readonly || m.kind == .Getter || is_event(c)) {
			emit_members(members_of(family(c)), own, target, self, env, p.hint, uses, depth + 1)
			return
		}
		base: [dynamic]Field
		if self != nil && strings.contains(path, "$0$") { append(&base, Field{name = "self", odin = "self", shape = class_shape(self)}) }
		if t := m.type; t != nil && t.kind == .Name && !m.optional && len(t.args) == 2 && (t.name == "Record" || t.name == "Map") && t.args[0].kind == .Name && t.args[0].name == "string" {
			emit_named(t, own, fmt.aprintf("%s_set_%s", name, snake(m.name)), target, base[:], p, m.doc, uses)
			return
		}
		if m.kind != .Setter {
			s := shape(m.type, p)
			s.optional ||= m.optional
			if len(s.either) > 0 && emit_either(own, base[:], target, s.either, m.doc, uses) {} else if s.kind == .None || s.kind == .Void || s.kind == .Callback { if s.kind != .Callback { lose(own, describe(m.type)) } } else { emit(own, base[:], target, s, m.doc, uses) }
		}
		p.out = false
		s := shape(m.type, p)
		s.optional ||= m.optional
		if s.kind == .None || s.kind == .Void { return }
		set := fmt.aprintf("%s_set_%s", name, snake(m.name))
		field := Field{name = "value", odin = "value", shape = s}
		value := fmt.aprintf("$%d$", len(base))
		mutable := !s.literal && !s.optional && len(s.others) == 0 && s.kind >= .Vec2 && s.kind <= .Mat4
		switch {
		case m.kind == .Getter && settable: return // the setter comes too
		case (m.readonly || m.kind == .Getter) && !mutable: return
		case m.readonly || m.kind == .Getter: append(&base, field); emit(set, base[:], fmt.aprintf("%s.set(...%s)" if takes_parts(m.type, s.kind) else "%s.copy(%s)", target, value), {kind = .Void}, "", uses)
		case: append(&base, field); emit(set, base[:], fmt.aprintf("%s = %s", target, value), {kind = .Void}, "", uses)
		}
	}
}

// What gives one of several kinds is asked for each: only the call for the right one gives something.
emit_either :: proc(name: string, params: []Field, call: string, kinds: []Shape, doc: string, uses: []Public) -> bool {
	records := 0
	for k in kinds { if k.kind == .Record { records += 1 } }
	offered := 0
	for k in kinds {
		s := k
		s.optional, s.others = true, nil
		type := ts_type(s)
		test, copied := "", ""
		uses := uses
		#partial switch s.kind {
		case .Text: test = "typeof $v === \"string\""
		case .Number, .Double, .Integer: test = "typeof $v === \"number\""
		case .Class: test = fmt.aprintf("$v instanceof %s", type); uses = with(uses, public[s.decl])
		case .Vec2, .Vec3, .Vec4, .Quat, .Euler, .Color, .Mat3, .Mat4: if !s.literal { test = fmt.aprintf("$v instanceof %s", type); copied = ".clone()"; uses = with(uses, {module = "three", name = type}) } // Clay gives a view of its own
		case .Record:
			// Told from texts alone.
			if records > 1 { continue }
			for other in kinds { if other.kind != .Text && other.kind != .Record { type = "" } }
			test = "$v !== undefined && $v !== null && typeof $v !== \"string\""
			for _, p in public { if local_type(p) == type { uses = with(uses, p); break } }
		}
		if test == "" || type == "" { continue }
		emit(name if offered == 0 else fmt.aprintf("%s_%s", name, kind_name(s)), params, fmt.aprintf("((): %s | undefined => {{ const $v = %s; return %s ? $v%s : undefined; }})()", type, call, test, copied), s, doc if offered == 0 else "", uses)
		offered += 1
	}
	return offered > 0
}

// Values under names: one is read or written by its name.
emit_named :: proc(t: ^Type, own, set, target: string, base: []Field, place: Place, doc: string, uses: []Public) {
	p := place
	key := len(base)
	params := make([dynamic]Field)
	append(&params, ..base)
	append(&params, Field{name = "name", odin = "name", shape = {kind = .Text}})
	s := shape(t.args[1], p)
	if s.kind == .None || s.kind == .Void || s.kind == .Callback { lose(own, describe(t)); return }
	s.optional = true
	is_map := t.name == "Map"
	emit(own, params[:], fmt.aprintf("%s.get($%d$)" if is_map else "%s[$%d$]", target, key), s, doc, uses)
	p.out = false
	v := shape(t.args[1], p)
	if v.kind == .None || v.kind == .Void || v.optional { return }
	append(&params, Field{name = "value", odin = "value", shape = v})
	emit(set, params[:], fmt.aprintf("%s.set($%d$, $%d$)" if is_map else "%s[$%d$] = $%d$", target, key, key + 1), {kind = .Void}, "", uses)
}

// Whether a vector has a method `set` that takes its numbers, which spares making another vector to copy from. A new Euler or Color is more than
// its numbers: an order, a colour space.
takes_parts :: proc(t: ^Type, kind: Kind) -> bool {
	count := 2 if kind == .Vec2 else 3 if kind == .Vec3 else 4 if kind == .Vec4 || kind == .Quat else 0
	if count == 0 || t.kind != .Name { return false }
	for m in members_of(lookup(t)) {
		if m.kind != .Method || m.name != "set" || m.static || m.func == nil || len(m.func.params) < count { continue }
		fits := true
		for p, i in m.func.params { if p.rest || (i < count && (p.type == nil || p.type.kind != .Name || p.type.name != "number")) || (i >= count && !p.optional) { fits = false } }
		if fits { return true }
	}
	return false
}

// What forgets a handle to an object of the class `d`, which has no ancestor.
release_piece :: proc(d: ^Decl) {
	t := type_name(d)
	name := snake(t)
	p, fresh := piece(fmt.aprintf("release_%s", name))
	if !fresh { return }
	before := current
	current = p
	table_of(d)
	p.code = fmt.aprintf("function release_%s(place: number): void {{ const thing = things_%s[place]; if (place === 0 || thing === undefined) {{ return; }} places_%s.delete(thing); things_%s[place] = undefined; free_%s.push(place); }}\n", name, t, t, t, t)
	current = before
}

emit_members :: proc(members: []Member, name, path: string, self: ^Decl, env: map[string]^Type, hint: string, uses: []Public, depth := 0) {
	for pass in 0 ..< 2 { // methods first: setVolume comes before the setter of a field `volume`
		for m in members {
			if m.hidden || m.kind == .New || (m.kind == .Method) != (pass == 0) { continue }
			settable := false
			if m.kind == .Getter { for n in members { settable ||= n.kind == .Setter && n.name == m.name } }
			emit_member(m, name, path, self, env, hint, uses, settable, depth)
		}
	}
}

emit_class :: proc(d: ^Decl) {
	list := family(d)
	t := type_name(d)
	name := snake(t)
	p := parent(d)
	fmt.sbprintf(&odin, "\n")
	if d.doc != "" { fmt.sbprintf(&odin, "// %s\n", strings.trim_space(strings.trim_suffix(strings.trim_prefix(d.doc, "/**"), "*/"))) }
	if p == nil { fmt.sbprintf(&odin, "%s :: struct {{ handle: i32 }}\n", t) } else { fmt.sbprintf(&odin, "%s :: struct {{ using %s: %s }}\n", t, fmt.tprintf("as_%s", snake(type_name(p))), type_name(p)) }
	env := make(map[string]^Type)
	for g in d.generics { env[g.name] = g.default if g.default != nil else g.limit }
	all := make([dynamic]Member)
	append(&all, ..members_of(list))
	for at := ancestor(d); at != nil && at != p; at = ancestor(at) { for m in members_of(family(at)) { if m.kind != .New { append(&all, m) } } } // from ancestors that are not offered
	made_by_ancestor := true
	for m in all { if m.kind == .New { made_by_ancestor = false } }
	for at := ancestor(d); at != nil && made_by_ancestor; at = ancestor(at) {
		for m in members_of(family(at)) { if m.kind == .New { append(&all, m); made_by_ancestor = false } }
	}
	members := all[:]
	self := "$0$"
	made := 0
	uses := []Public{public[d]}
	for m in members {
		if m.kind != .New || m.hidden || d.abstract { continue }
		made += 1
		emit_call(fmt.aprintf("%s_new", name) if made == 1 else fmt.aprintf("%s_new_%d", name, made), fmt.aprintf("new %s", t), m.func, d, env, fmt.aprintf("%sNew", t), m.doc, d, uses)
	}
	// Clay stops a program that takes an object for what it is not, so one has to be able to ask.
	if p != nil { emit(fmt.aprintf("is_%s", name), []Field{{name = "object", odin = "object", shape = {kind = .Class, decl = root(d)}}}, fmt.aprintf("$0$ instanceof %s", t), {kind = .Bool}, "", uses) }
	fixed, own: [dynamic]Member
	for m in members { append(&fixed if m.static else &own, m) }
	emit_members(own[:], name, self, d, env, t, nil)
	emit_members(fixed[:], name, t, d, env, t, uses)
	if p == nil {
		release_piece(d)
		fmt.sbprintf(&odin, "release_%s :: #force_inline proc \"contextless\" (self: %s) {{ raw_release_%s(self.handle) }}\n", name, t, name)
		fmt.sbprintf(&raws, "\t@(link_name = \"release_%s\") raw_release_%s :: proc(self: i32) ---\n", name, name)
		append(&released, fmt.aprintf("release_%s", name))
	}
}
released: [dynamic]string
procedures: int

emit_const :: proc(d: ^Decl) {
	p := public[d]
	t := fmt.aprintf("%s%s", p.prefix, p.name)
	inside := local_name(p)
	uses := []Public{p} if p.module != "" else nil
	members := d.members if d.kind == .Namespace else d.type.members
	if d.kind == .Const && d.type.kind != .Object {
		if d.type.kind == .Number { if t not_in used_names { used_names[t] = "constant"; fmt.sbprintf(&odin, "%s :: %s\n", t, d.type.name) }; return }
		if d.type.kind == .Text { if t not_in used_names { used_names[t] = "constant"; fmt.sbprintf(&odin, "%s :: \"%s\"\n", t, d.type.name) }; return }
		if c := hidden_class(d.type); c != nil {
			emit_members(members_of(family(c)), snake(t), inside, nil, nil, t, uses)
			return
		}
		s := shape(d.type, {name = d.name, out = true, hint = t})
		if s.kind == .None { lose(t, describe(d.type)); return }
		emit(snake(t) if p.module != "" else fmt.aprintf("the_%s", snake(t)), nil, inside, s, d.doc, uses) // `document` itself would be hidden
		return
	}
	numbers := true
	for m in members { if m.type == nil || (m.type.kind != .Number && m.type.kind != .Text) { numbers = false } }
	if numbers {
		for m in members { if m.type.kind == .Number { n := fmt.aprintf("%s_%s", t, m.name); if n not_in used_names { used_names[n] = "constant"; fmt.sbprintf(&odin, "%s :: %s\n", n, m.type.name) } } }
		return
	}
	emit_members(members, snake(t), inside, nil, nil, t, uses)
}
