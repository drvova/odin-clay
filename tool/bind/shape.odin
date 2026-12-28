#+feature dynamic-literals
package bind

import "core:fmt"
import "core:slice"
import "core:strings"

// How a TypeScript type crosses to Odin. What the engine keeps is a handle: a place in a table of its class's oldest ancestor. All else goes by value.

Kind :: enum { None, Void, Number, Double, Integer, Paint, Bool, Text, Enum, Choice, Class, Vec2, Vec3, Vec4, Quat, Euler, Color, Mat3, Mat4, Record, List, Typed, Callback }
Shape :: struct {
	kind:     Kind,
	optional: bool,
	null:     bool, // what is not there is null, not undefined
	unheard:  bool, // a callback that TypeScript always wants, though Odin may leave it out
	heard:    string, // the table of a listener that can be taken away again
	heard_as: string, // and its type in TypeScript
	said:     string, // how a Text is had from what is none, as an error
	literal:  bool, // a vector that is a plain record in TypeScript
	or_list:  bool, // may also be a list of these, which counts as its first
	name:     string, // of an Enum, a Record or a Callback in Odin; the array class of a Typed; the numbers of a Choice
	decl:     ^Decl, // of a Class
	record:   ^Record,
	element:  ^Shape, // of a List
	named:    bool, // the List is a record in TypeScript, and each of it has a name and a value
	either:   []Shape, // of nothing else: Clay gives one of these
	among:    []Shape, // what else a List may hold in TypeScript, which takes no list of fewer kinds for it
	call:     ^Call,
	others:   []Shape, // what else it may be instead
}
Field :: struct { name, odin: string, shape: Shape, offset: int, mutable: bool }
Record :: struct {
	name, type_text: string,
	fields:          []Field,
	size, align:     int,
	bad:             string,
	mixed, lists:    bool,
	readonly:        bool, // something in it is, and Clay gives no such thing where the name of the type is asked for
	written:         bool, // what is not readonly in it is there for a callback to change
	single:          Public, // the object that Clay has only one of, among what is fixed
	fixed:           []Member, // of a kind: what can have only one value, which Odin is not asked for
	kinds:           []^Record, // it is one of these and has no fields of its own; in Odin a union
	tag:             string, // the field by which one that Clay gives shows its kind
}
Enum :: struct { name, type_text: string, values: []string }
Call :: struct { name: string, params: []Field, gives: Shape }

Place :: struct { env: map[string]^Type, self: ^Decl, alias: ^Decl, hint, name: string, out: bool } // alias: the last one on the way here

enums: map[string]^Enum // by their values
enum_order: [dynamic]^Enum
records: map[string]^Record
record_order: [dynamic]^Record
calls: [dynamic]^Call
used_names: map[string]string // in Odin, and what for

Public :: struct { module, name, prefix: string, interface: bool }
public: map[^Decl]Public

find :: proc(s: ^Scope, name: string, depth := 0) -> []^Decl {
	if s == nil || depth > 12 { return nil }
	if list, ok := s.decls[name]; ok { return list[:] }
	if a, ok := s.aliases[name]; ok { if found := find(scopes[a.from], a.name, depth + 1); found != nil { return found } }
	for star in s.stars { if found := find(scopes[star], name, depth + 1); found != nil { return found } }
	return nil
}
lookup :: proc(t: ^Type) -> []^Decl {
	s := scopes[t.from] if t.from != "" else t.scope
	if found := find(s, t.name); found != nil { return found }
	return find(scopes[""], t.name)
}

// What a class or an interface is known by; a class may also be written as an interface and a constant that can be called with `new`.
the_class :: proc(list: []^Decl) -> ^Decl {
	for d in list { if d.kind == .Class { return d } }
	for d in list { if d.kind == .Interface { return d } }
	return nil
}
members_of :: proc(list: []^Decl) -> []Member {
	out: [dynamic]Member
	for d in list {
		if d.kind == .Class || d.kind == .Interface { append(&out, ..d.members) }
		if d.kind == .Const && d.type != nil && the_class(list) != nil && the_class(list).kind == .Interface { for m in d.type.members { if m.kind == .New { append(&out, m) } } }
	}
	return out[:]
}
family :: proc(d: ^Decl) -> []^Decl { return find(d.scope, d.name) }
is_class :: proc(list: []^Decl) -> bool {
	d := the_class(list)
	if d == nil { return false }
	if d.kind == .Class { return true }
	for m in members_of(list) { if m.kind == .New { return true } }
	return false
}
ancestor :: proc(d: ^Decl) -> ^Decl {
	for f in family(d) { if f.extends != nil && f.extends.kind == .Name { if p := the_class(lookup(f.extends)); p != nil && p != d { return p } } }
	return nil
}
// The nearest ancestor that is offered. Clay casts only to classes, so an interface stands for itself.
parent :: proc(d: ^Decl) -> ^Decl {
	if !is_class(family(d)) { return nil }
	for at := ancestor(d); at != nil; at = ancestor(at) { if type_name(at) != "" { return at } }
	return nil
}
// The oldest one.
root :: proc(d: ^Decl) -> ^Decl { at := d; for { p := parent(at); if p == nil { return at }; at = p } }

// The class of a type that Clay does not offer under a name, or not as a value, though objects of it can be reached.
hidden_class :: proc(t: ^Type) -> ^Decl {
	if t != nil && t.kind == .Of && t.args == nil { for d in lookup(t) { if d.kind == .Const { return hidden_class(d.type) } } }
	if t == nil || t.kind != .Name || len(t.args) > 0 { return nil }
	d := the_class(lookup(t))
	if is_event(d) { return d }
	return d if d != nil && d.kind == .Class && value_kind(d) == .None && type_name(d) == "" else nil
}
// Something to connect to, like Humanoid.died. Clay lets a program call its methods where it stands, but not keep it.
is_event :: proc(d: ^Decl) -> bool {
	if d == nil || d.kind != .Interface { return false }
	for m in d.members { if m.kind == .Method && m.name == "connect" { return true } }
	return false
}
singles: map[^Decl]Public // hidden classes with one object, which is offered

type_name :: proc(d: ^Decl) -> string { p, ok := public[d]; return local_type(p) if ok else "" }
// An interface that goes by handle, because it holds more than plain values, is an Object, as its plain record has the name itself.
local_type :: proc(p: Public) -> string { return fmt.aprintf("%s%s%s", p.prefix, p.name, "Object" if p.interface else "") }

VALUES := map[string]Kind{"Vector2" = .Vec2, "Vector3" = .Vec3, "Vector4" = .Vec4, "Quaternion" = .Quat, "Euler" = .Euler, "Color" = .Color, "Matrix3" = .Mat3, "Matrix4" = .Mat4}
value_kind :: proc(d: ^Decl) -> Kind { return VALUES[d.name] if d.kind == .Class && strings.has_suffix(d.scope.name, fmt.tprintf("%s%s", math_folder, d.name)) else .None }

TYPED := []string{"Float32Array", "Uint8Array", "Uint32Array", "Uint16Array", "Int32Array", "Int16Array", "Int8Array", "Float64Array", "Uint8ClampedArray"}

// TypeScript has one kind of number. The name tells what is a whole number and what needs more than 24 bits.
number_kind :: proc(name: string) -> Kind {
	if named_by(name, doubles[:]) { return .Double }
	if named_by(name, wholes[:]) { return .Integer }
	return .Number
}

shape :: proc(t: ^Type, p: Place) -> Shape {
	if t == nil { return {} }
	#partial switch t.kind {
	case .Name: return shape_of_name(t, p)
	case .Text: return enum_shape({t}, p)
	case .Number: return {kind = .Choice, name = t.name}
	case .Truth: return {kind = .Bool}
	case .Array: return list_shape(t.args[0], p)
	case .Union: return union_shape(t, p)
	case .Object: return object_shape(t, t.members, "", p)
	case .Func: return call_shape(t.func, p)
	case .Both: if members, ok := members_of_both(t); ok { return object_shape(t, members, p.hint, p) }
	case .Part: if part := part_of(t); part != nil { return shape(part, p) }
	case .Of:
		if number := constant_of(t); number != nil { return shape(number, p) }
		if all := constants_of(t); len(all) > 0 { either := Type{kind = .Union, args = all}; return union_shape(&either, p) }
	}
	return {}
}

// What a record of the type A & B has; not ok when one of them is no plain record.
members_of_both :: proc(t: ^Type) -> (members: []Member, ok: bool) {
	if t.kind == .Object { return t.members, true }
	all: [dynamic]Member
	#partial switch t.kind {
	case .Both: for a in t.args { append(&all, ..members_of_both(a) or_return) }
	case .Name:
		list := lookup(t)
		if len(t.args) > 0 || len(list) == 0 { return }
		if d := the_class(list); d != nil { return members_of(list), d.kind == .Interface }
		for d in list { if d.kind == .Alias && len(d.generics) == 0 { return members_of_both(d.type) } }
		return
	case: return
	}
	return all[:], true
}

// The values of `typeof GROUP.ONE` or `(typeof GROUP)[keyof typeof GROUP]`, where a constant is a record of numbers or texts.
constants_of :: proc(t: ^Type) -> []^Type {
	out: [dynamic]^Type
	if len(t.args) != 1 { return nil }
	for d in lookup(t) {
		if d.kind != .Const || d.type == nil || d.type.kind != .Object { continue }
		for m in d.type.members {
			if t.args[0].name != ANY && t.args[0].name != m.name { continue }
			if m.type == nil || (m.type.kind != .Number && m.type.kind != .Text) { return nil }
			append(&out, m.type)
		}
	}
	return out[:]
}

// The type that a field has in a class, for `CLASS["field"]`.
part_of :: proc(t: ^Type) -> ^Type {
	d := the_class(lookup(t.args[0]))
	if d == nil { return nil }
	for at := d; at != nil; at = parent(at) { for m in members_of(family(at)) { if m.name == t.name && !m.hidden && m.type != nil && m.type != t { return m.type } } }
	return nil
}

// The number a constant is, for `typeof` it.
constant_of :: proc(t: ^Type) -> ^Type {
	for d in lookup(t) { if d.kind == .Const && d.type != nil && d.type.kind == .Number { return d.type } }
	return nil
}

// `Partial<T>`: of what a record T has, anything may be left out.
partial_shape :: proc(of: ^Type, p: Place) -> Shape {
	if of.name not_in partials {
		all, ok := members_of_both(of)
		if !ok || of.kind != .Name { return {} }
		members := slice.clone(all)
		for &m in members { m.optional = true }
		partials[of.name] = members // kept, as a record is known again by the place of its members
	}
	return object_shape(of, partials[of.name], fmt.aprintf("%sPartial", identifier(of.name)), p)
}
partials: map[string][]Member

shape_of_name :: proc(t: ^Type, place: Place) -> Shape {
	p := place
	if t.from == "" { if given, ok := p.env[t.name]; ok { return {} if given == nil || given == t else shape(given, p) } }
	if other, ok := types[t.name]; ok && other != t { return shape(other, p) if other.name != t.name else {} }
	switch t.name {
	case "number": return {kind = number_kind(p.name)}
	case "string": return {kind = .Text}
	case "boolean": return {kind = .Bool}
	case "void", "undefined", "null", "never": return {kind = .Void}
	case "this": return class_shape(p.self) if p.self != nil else {}
	case "Array", "ReadonlyArray": return list_shape(t.args[0], p) if len(t.args) == 1 else {}
	case "ColorRepresentation": return {kind = .Paint}
	case "Readonly": return shape(t.args[0], p) if len(t.args) == 1 else {}
	case "Record": if len(t.args) == 2 && t.args[0].kind == .Name && t.args[0].name == "string" && !p.out { return named_shape(t.args[1], p) }; return {}
	case "Partial": if len(t.args) == 1 { return partial_shape(t.args[0], p) }; return {}
	}
	if t.name == "TypedArray" {
		s := Shape{kind = .Typed, name = "Float32Array"}
		if !p.out { s.others = slice.clone([]Shape{{kind = .Typed, name = "Uint8Array"}, {kind = .Typed, name = "Uint16Array"}, {kind = .Typed, name = "Uint32Array"}, {kind = .Typed, name = "Int32Array"}}) }
		return s
	}
	if slice.contains(TYPED, t.name) { return {kind = .Typed, name = t.name} }
	list := lookup(t)
	for d in list {
		if d.kind != .Alias || the_class(list) != nil { continue }
		p.env = make(map[string]^Type)
		for g, i in d.generics { p.env[g.name] = t.args[i] if i < len(t.args) else g.default if g.default != nil else g.limit }
		p.hint, p.alias = d.name, d
		if d.type.kind == .Object {
			s := object_shape(d.type, d.type.members, d.name, p)
			if s.kind == .Record && !s.record.mixed && !s.record.readonly { s.record.type_text = alias_text(p, d.type) }
			return s
		}
		if d.type.kind == .Both { if members, ok := members_of_both(d.type); ok { return object_shape(d.type, members, d.name, p, nil, d.type) } }
		return shape(d.type, p)
	}
	d := the_class(list)
	if d == nil { return {} }
	if value := value_kind(d); value != .None { return {kind = value} }
	if is_class(list) { return class_shape(d) }
	p.env = make(map[string]^Type)
	for g, i in d.generics { p.env[g.name] = t.args[i] if i < len(t.args) else g.default if g.default != nil else g.limit }
	return object_shape(t, members_of(list), d.name, p, d)
}

// The name that Clay offers for a type that stands for `t` alone; "" if there is none.
alias_text :: proc(p: Place, t: ^Type) -> string { return local_type(public[p.alias]) if p.alias != nil && p.alias.type == t && p.alias in public && len(p.alias.generics) == 0 else "" }

class_shape :: proc(d: ^Decl) -> Shape { return {kind = .Class, decl = d} if type_name(d) != "" && type_name(root(d)) != "" else {} }

list_shape :: proc(of: ^Type, p: Place) -> Shape {
	e := shape(of, p)
	if len(e.others) > 0 {
		// A list of this or that is offered as a list of each.
		if p.out || e.optional { return {} }
		lists: [dynamic]Shape
		for one, i in e.others { if i == 0 { first := e; first.others = nil; append(&lists, list_of(first, p)) }; append(&lists, list_of(one, p)) }
		kept: [dynamic]Shape
		elements: [dynamic]Shape
		for l in lists { if l.kind != .None { append(&kept, l); append(&elements, l.element^) } }
		for &l in kept { l.among = elements[:] }
		if len(kept) == 0 { return {} }
		out := kept[0]
		out.others = kept[1:]
		return out
	}
	return list_of(e, p)
}
// Values under names, as a list of both.
named_shape :: proc(of: ^Type, p: Place) -> Shape {
	e := shape(of, p)
	if e.kind == .None || e.kind == .Void || e.kind == .Typed || e.kind == .Callback || e.optional || len(e.others) > 0 || ts_type(e) == "" { return {} }
	id := fmt.aprintf("named %s", odin_type(e))
	r, known := records[id]
	if !known {
		plain_name, _ := strings.replace_all(odin_type(e), "[]", "List_")
		size, align := layout(e)
		r = new_clone(Record{name = claim(fmt.aprintf("Named_%s", plain_name), "record"), align = max(align, 4)})
		at := align_up(8, align)
		r.fields = slice.clone([]Field{{name = "name", odin = "name", shape = {kind = .Text}}, {name = "value", odin = "value", shape = e, offset = at}})
		r.size = align_up(at + size, r.align)
		records[id] = r
		append(&record_order, r)
	}
	return {kind = .List, named = true, element = new_clone(Shape{kind = .Record, record = r, name = r.name})}
}

list_of :: proc(element: Shape, p: Place) -> Shape {
	e := element
	if e.kind == .None || e.kind == .Void || e.kind == .Typed || e.kind == .Callback || e.optional { return {} }
	if e.kind == .Integer || e.kind == .Double { e.kind = .Number }
	if !p.out && ts_type(e) == "" { return {} }
	return {kind = .List, element = new_clone(e)}
}

flat :: proc(t: ^Type, p: Place, out: ^[dynamic]^Type) {
	if t.kind == .Part { if part := part_of(t); part != nil { flat(part, p, out); return } }
	if t.kind == .Union { for a in t.args { flat(a, p, out) }; return }
	if t.kind == .Of { if number := constant_of(t); number != nil { append(out, number); return }; if all := constants_of(t); len(all) > 0 { append(out, ..all); return } }
	if t.kind == .Name && t.name != "ColorRepresentation" && t.name not_in p.env {
		list := lookup(t)
		if len(list) > 0 && the_class(list) == nil { for d in list { if d.kind == .Alias && len(d.generics) == 0 && (d.type.kind == .Union || d.type.kind == .Text) { flat(d.type, p, out); return } } }
	}
	append(out, t)
}

union_shape :: proc(t: ^Type, p: Place) -> Shape {
	all, rest: [dynamic]^Type
	flat(t, p, &all)
	optional, null, undefined := false, false, false
	texts, numbers, truths := 0, 0, 0
	for a in all {
		if a.kind == .Name && (a.name == "undefined" || a.name == "null") { optional = true; if a.name == "null" { null = true } else { undefined = true }; continue }
		append(&rest, a)
		if a.kind == .Text { texts += 1 }
		if a.kind == .Number { numbers += 1 }
		if a.kind == .Truth { truths += 1 }
	}
	out: Shape
	if len(rest) > 1 && all_records(rest[:]) { out = kinds_shape(t, rest[:], p) } // else each of them has a call of its own
	switch {
	case out.kind != .None:
	case len(rest) == 0: return {kind = .Void}
	case texts == len(rest): out = enum_shape(rest[:], p)
	case numbers == len(rest):
		names := make([]string, len(rest))
		for r, i in rest { names[i] = r.name }
		slice.sort(names)
		out = {kind = .Choice, name = strings.join(names, " ")}
	case truths == len(rest): out = {kind = .Bool}
	case:
		found: [dynamic]Shape
		typed := false
		for r in rest { if r.kind == .Text && len(rest) > 1 { continue }; s := shape(r, p); if s.kind == .Typed { typed = true }; if s.kind != .None && s.kind != .Void { append(&found, s) } }
		if texts > 0 {
			chosen: [dynamic]^Type
			for r in rest { if r.kind == .Text { append(&chosen, r) } }
			append(&found, Shape{kind = .Text} if p.out else enum_shape(chosen[:], p))
		}
		kept: [dynamic]Shape
		or_list := false
		for s in found {
			if s.kind == .List && typed { continue }
			if s.kind == .List && s.element.kind == .Class && len(kept) > 0 && kept[0].kind == .Class { or_list = true; continue }
			known := false
			for k in kept { if odin_type(k) == odin_type(s) { known = true } }
			if !known { append(&kept, s) }
		}
		if len(kept) == 0 { return {} }
		if p.out && (len(kept) > 1 || len(found) < len(rest) && texts == 0) { return {either = kept[:]} }
		out = kept[0]
		out.or_list = or_list
		out.others = kept[1:]
	}
	out.optional ||= optional
	out.null = null && !undefined
	return out
}

all_records :: proc(types: []^Type) -> bool { for t in types { if t.kind != .Object { return false } }; return true }

// One of several records. A kind is called after its first field with a fixed text, such as `type: "float"`, or else after the first that no other
// kind must have.
kinds_shape :: proc(t: ^Type, types: []^Type, place: Place) -> Shape {
	key := fmt.aprintf("%p kinds %v", t, place.out)
	if r, ok := records[key]; ok { return {kind = .Record, record = r, name = r.name} if r.bad == "" else {} }
	r := new(Record)
	records[key] = r
	r.type_text = alias_text(place, t)
	if place.out { r.tag = tag_of(types) }
	if r.tag == "" if place.out else r.type_text == "" { r.bad = "nothing tells its kinds apart" if place.out else "it has no name"; return {} }
	r.name = claim(place.hint, "record")
	kinds := make([dynamic]^Record)
	for one, i in types {
		fixed, asked: [dynamic]Member
		for m in one.members { append(&fixed if m.kind == .Property && !m.optional && m.type != nil && (m.type.kind == .Text || m.type.kind == .Truth) else &asked, m) }
		name := fmt.aprint(i + 1)
		for m in fixed { if m.type.kind == .Text { name = identifier(m.type.name); break } }
		if len(fixed) == 0 { for m in asked { if !m.optional && only_here(m.name, one, types) { name = identifier(m.name); break } } }
		s := object_shape(one, asked[:], fmt.aprintf("%s%s", place.hint, name), place)
		if s.kind != .Record || s.record.mixed { r.bad = "a kind of it cannot be written"; return {} }
		s.record.fixed = fixed[:]
		r.lists ||= s.record.lists
		r.size, r.align = max(r.size, s.record.size), max(r.align, s.record.align)
		append(&kinds, s.record)
	}
	r.kinds = kinds[:]
	r.size = align_up(r.size + 1, r.align) // Odin puts the number of the kind behind the largest
	if r.name in refused { r.bad = "a compiler does not take it"; lose(r.name, r.bad); return {} }
	append(&record_order, r)
	return {kind = .Record, record = r, name = r.name}
}
// The field that has another fixed text in each of the records; "" if there is none.
tag_of :: proc(types: []^Type) -> string {
	next: for m in types[0].members {
		texts: [dynamic]string
		for t in types {
			text := ""
			for n in t.members { if n.name == m.name && !n.optional && n.type != nil && n.type.kind == .Text { text = n.type.name } }
			if text == "" || slice.contains(texts[:], text) { continue next }
			append(&texts, text)
		}
		return m.name
	}
	return ""
}
only_here :: proc(name: string, here: ^Type, types: []^Type) -> bool {
	for t in types { if t != here { for m in t.members { if m.name == name && !m.optional { return false } } } }
	return true
}
kind_place :: proc(r: ^Record) -> (at: int) { for k in r.kinds { at = max(at, k.size) }; return }

SIGNS := map[string]string{"==" = "Equal", "!=" = "Not_Equal", ">" = "Greater", "<" = "Less", ">=" = "Greater_Equal", "<=" = "Less_Equal"}
identifier :: proc(text: string) -> string {
	if sign, ok := SIGNS[text]; ok { return sign }
	b: strings.Builder
	up := true
	for c in transmute([]u8)text {
		if !is_word(c) || c == '$' { up = true; continue }
		if up && c >= 'a' && c <= 'z' { strings.write_byte(&b, c - 32) } else { strings.write_byte(&b, c) }
		up = false
	}
	name := strings.to_string(b)
	if name == "" { return "None" }
	return fmt.aprintf("_%s", name) if name[0] >= '0' && name[0] <= '9' else name
}

claim :: proc(name, what: string) -> string {
	out := name
	for n := 2; (out in used_names); n += 1 { out = fmt.aprintf("%s_%d", name, n) }
	used_names[out] = what
	return out
}

enum_shape :: proc(types: []^Type, p: Place) -> Shape {
	values := make([dynamic]string)
	for t in types { if !slice.contains(values[:], t.name) { append(&values, t.name) } }
	sorted := slice.clone(values[:])
	slice.sort(sorted)
	key := strings.join(sorted, "|")
	e, ok := enums[key]
	if !ok {
		e = new(Enum)
		e.name = claim(p.hint, "enum")
		e.values = values[:]
		b: strings.Builder
		for v, i in values { fmt.sbprintf(&b, "%s\"%s\"", " | " if i > 0 else "", v) }
		e.type_text = strings.to_string(b)
		enums[key] = e
		append(&enum_order, e)
	}
	return {kind = .Enum, name = e.name}
}

call_shape :: proc(f: ^Func, place: Place) -> Shape {
	c := new(Call)
	p := place
	params: [dynamic]Field
	hint := p.hint
	for a in f.params {
		p.name, p.out, p.hint = a.name, true, fmt.aprintf("%s%s", hint, identifier(a.name))
		s := shape(a.type, p)
		if a.type.kind == .Name && a.type.name == "unknown" { s = {kind = .Text, said = "String(%s)"} }
		if a.type.kind == .Name && a.type.name == "Error" { s = {kind = .Text, said = "%s.message"} }
		if s.kind == .None || a.rest { return {} }
		append(&params, Field{name = a.name, odin = odin_name(a.name), shape = s})
	}
	p.name, p.out, p.hint = "", false, fmt.aprintf("%sResult", hint)
	c.gives = shape(f.gives, p)
	#partial switch c.gives.kind {
	case .Void, .Number, .Bool:
	case .Class: if c.gives.optional { return {} }
	case .None: c.gives = {kind = .Void}
	case: return {}
	}
	c.params = params[:]
	return {kind = .Callback, call = c}
}

align_up :: proc(n, to: int) -> int { return (n + to - 1) / to * to }

// The size of what stands in a record, without the mark that an optional one has.
layout :: proc(s: Shape) -> (size, align: int) {
	switch s.kind {
	case .Number, .Integer, .Paint, .Enum, .Choice, .Class, .Record: return 4, 4
	case .Double: return 8, 8
	case .Bool: return 1, 1
	case .Text, .List, .Typed, .Vec2, .Callback: return 8, 4
	case .Vec3, .Euler, .Color: return 12, 4
	case .Vec4, .Quat: return 16, 4
	case .Mat3: return 36, 4
	case .Mat4: return 64, 16
	case .None, .Void:
	}
	return 0, 1
}
// These say by being empty that they are not there; anything else optional is a Maybe.
has_nothing :: proc(s: Shape) -> bool { return s.kind == .Class || s.kind == .Text || s.kind >= .Record }

object_shape :: proc(t: ^Type, members: []Member, name: string, place: Place, d: ^Decl = nil, both: ^Type = nil) -> Shape {
	numbers := 0
	names := make([dynamic]string)
	for m in members { if m.kind == .Property && !m.optional && m.type != nil && m.type.kind == .Name && m.type.name == "number" { numbers += 1 }; append(&names, m.name) }
	if len(members) > 0 && numbers == len(members) {
		switch strings.join(names[:], "") {
		case "xy": return {kind = .Vec2, literal = true}
		case "xyz": return {kind = .Vec3, literal = true}
		case "xyzw": return {kind = .Quat, literal = true}
		}
	}
	b: strings.Builder
	fmt.sbprintf(&b, "%p %v", rawptr(d) if d != nil else rawptr(both) if both != nil else rawptr(raw_data(members)), place.out)
	for g in (d.generics if d != nil else nil) { fmt.sbprintf(&b, " %s", describe(place.env[g.name])) }
	if d == nil { given, _ := slice.map_keys(place.env); slice.sort(given); for g in given { fmt.sbprintf(&b, " %s", describe(place.env[g])) } }
	key := strings.to_string(b)
	if r, ok := records[key]; ok {
		if r.bad == "" { return {kind = .Record, record = r, name = r.name} }
		return class_shape(d) if d != nil && place.out else {}
	}
	r := new(Record)
	r.bad = "contains itself"
	records[key] = r
	r.type_text = local_type(public[d]) if d != nil && d in public && len(d.generics) == 0 else ""
	fields: [dynamic]Field
	fixed: [dynamic]Member
	p := place
	base := name if name != "" else place.hint
	bad := "" if len(members) > 0 else "nothing is known about it"
	for m in members {
		if m.hidden || m.kind == .New || m.kind == .Setter { continue }
		p.name, p.hint = m.name, fmt.aprintf("%s%s", base, identifier(m.name))
		if c := hidden_class(m.type); c != nil && c in singles && !place.out && d == nil {
			append(&fixed, Member{name = m.name, type = new_clone(Type{kind = .Name, name = local_name(singles[c])}), readonly = true})
			r.single = singles[c]
			continue
		}
		if place.out && d == nil && m.readonly && m.type != nil && m.type.kind == .Func { append(&partly, fmt.aprintf("%s: %s is a function", base, m.name)); continue }
		s := shape(m.type, p) if m.kind == .Property || m.kind == .Getter else {}
		if place.out && ((s.kind == .Typed && d != nil) || s.kind == .Callback || (d != nil && (s.kind == .List || (s.kind == .Record && s.record.lists)))) { s = {} } // could be large, and is copied each time
		s.optional ||= m.optional
		// Clay takes no type that is either a name or an object, nor a record type with a field of that kind.
		if m.optional && (s.kind == .Class || s.kind == .Record) { for o in s.others { if o.kind == .Text || o.kind == .Enum { s = {}; r.mixed = true } } }
		if s.kind == .Record && s.record.mixed { r.mixed = true }
		if m.readonly || (s.kind == .Record && s.record.readonly) { r.readonly = true }
		if s.kind == .List || (s.kind == .Record && s.record.lists) { r.lists = true }
		s.others = nil
		if s.kind == .None || s.kind == .Void || (s.kind == .Mat3 && s.optional) || (s.kind == .Mat4 && s.optional) {
			if m.optional && !place.out { lose_part(base, m.name, s, m.type); continue }
			bad = m.name
			break
		}
		append(&fields, Field{name = m.name, odin = odin_name(m.name), shape = s, mutable = !m.readonly})
	}
	r.bad = bad
	if d == nil && place.out && r.readonly { for f in fields { if f.mutable { r.written = true } } }
	if r.mixed { r.type_text = "" }
	if bad != "" { return class_shape(d) if d != nil && place.out else {} }
	r.align = 1
	for &f in fields {
		size, align := layout(f.shape)
		if f.shape.optional && !has_nothing(f.shape) { size = align_up(size + 1, align) }
		f.offset = align_up(r.size, align)
		r.size = f.offset + size
		r.align = max(r.align, align)
	}
	r.size = align_up(r.size, r.align)
	r.fields, r.fixed = fields[:], fixed[:]
	r.name = claim(base, "record")
	if r.name in refused { r.bad = "a compiler does not take it"; lose(r.name, r.bad); return {} }
	append(&record_order, r)
	return {kind = .Record, record = r, name = r.name}
}

KEYWORDS := []string{"in", "map", "matrix", "context", "string", "when", "defer", "struct", "enum", "union", "proc", "dynamic", "cast", "transmute", "distinct", "using", "where", "do", "or_else", "for", "if", "else", "return", "package", "import", "foreign", "switch", "case", "break", "continue", "fallthrough", "not_in", "bit_set", "asm", "or_return", "or_break", "or_continue", "auto_cast", "nil", "true", "false", "len", "min", "max", "clamp", "abs", "size_of", "type_of", "bool", "self", "data", "typeid", "any", "rune", "swizzle", "raw", "at", "out", "text", "room", "document"}

// getWorldPosition -> get_world_position, HTMLElement -> html_element, Object3D -> object3d
snake :: proc(name: string) -> string {
	upper :: proc(c: u8) -> bool { return c >= 'A' && c <= 'Z' }
	lower :: proc(c: u8) -> bool { return c >= 'a' && c <= 'z' }
	b: strings.Builder
	for i in 0 ..< len(name) {
		c := name[i]
		if i > 0 && upper(c) && name[i - 1] != '_' && (lower(name[i - 1]) || (upper(name[i - 1]) && i + 1 < len(name) && lower(name[i + 1]))) { strings.write_byte(&b, '_') }
		if c == '$' { continue }
		strings.write_byte(&b, c + 32 if upper(c) else c)
	}
	return strings.to_string(b)
}
odin_name :: proc(name: string) -> string {
	clean, _ := strings.replace_all(name, "-", "_")
	clean, _ = strings.replace_all(clean, ":", "_")
	out := snake(clean)
	return fmt.aprintf("%s_", out) if slice.contains(KEYWORDS, out) else out
}

bare_type :: proc(s: Shape) -> string {
	#partial switch s.kind {
	case .Number: return "f32"
	case .Double: return "f64"
	case .Integer, .Choice: return "i32"
	case .Paint: return "u32"
	case .Bool: return "bool"
	case .Text: return "string"
	case .Enum: return s.name
	case .Class: return type_name(s.decl)
	case .Vec2: return "Vec2"
	case .Vec3, .Euler, .Color: return "Vec3"
	case .Vec4: return "Vec4"
	case .Quat: return "quaternion128"
	case .Mat3: return "Mat3"
	case .Mat4: return "Mat4"
	case .Record: return s.name
	case .List: return fmt.aprintf("[]%s", bare_type(s.element^))
	case .Typed: return fmt.aprintf("[]%s", typed_element(s.name))
	case .Callback:
		b: strings.Builder
		strings.write_string(&b, "proc \"contextless\" (data: rawptr")
		for p in s.call.params { fmt.sbprintf(&b, ", %s: %s", p.odin, call_type(p.shape)) }
		strings.write_string(&b, ")")
		if s.call.gives.kind == .Number { strings.write_string(&b, " -> f32") }
		if s.call.gives.kind == .Bool { strings.write_string(&b, " -> b32") }
		if s.call.gives.kind == .Class { fmt.sbprintf(&b, " -> %s", bare_type(s.call.gives)) }
		return strings.to_string(b)
	}
	return ""
}
odin_type :: bare_type
// A class goes to a callback as its oldest ancestor would, in one number.
call_type :: proc(s: Shape) -> string {
	#partial switch s.kind {
	case .Class: return type_name(s.decl) if parent(s.decl) == nil else fmt.aprintf("^%s", type_name(s.decl))
	case .Bool: return "b32"
	case .Number, .Double, .Integer, .Choice, .Paint, .Enum: return bare_type(s)
	}
	return fmt.aprintf("^%s", bare_type(s))
}
field_type :: proc(s: Shape) -> string {
	if s.kind == .Record { return fmt.aprintf("^%s", s.name) }
	if s.kind == .Callback { return fmt.aprintf("struct {{ call: %s, data: rawptr }}", bare_type(s)) }
	return fmt.aprintf("Maybe(%s)", bare_type(s)) if s.optional && !has_nothing(s) else bare_type(s)
}
typed_element :: proc(name: string) -> string {
	switch name {
	case "Float32Array": return "f32"
	case "Float64Array": return "f64"
	case "Uint32Array": return "u32"
	case "Int32Array": return "i32"
	case "Uint16Array": return "u16"
	case "Int16Array": return "i16"
	case "Int8Array": return "i8"
	}
	return "u8"
}

ts_type :: proc(s: Shape) -> string {
	#partial switch s.kind {
	case .Number, .Double, .Integer: return "number"
	case .Paint: return "number"
	case .Bool: return "boolean"
	case .Text: return "string"
	case .Enum: for e in enum_order { if e.name == s.name { return e.type_text } }
	case .Choice: out, _ := strings.replace_all(s.name, " ", " | "); return out
	case .Class: return type_name(s.decl)
	case .Vec2: return "{ x: number; y: number }" if s.literal else "Vector2"
	case .Vec3: return "{ x: number; y: number; z: number }" if s.literal else "Vector3"
	case .Quat: return "{ x: number; y: number; z: number; w: number }" if s.literal else "Quaternion"
	case .Vec4: return "Vector4"
	case .Euler: return "Euler"
	case .Color: return "Color"
	case .Mat3: return "Matrix3"
	case .Mat4: return "Matrix4"
	case .Record: return s.record.type_text
	case .List:
		if s.named { return fmt.aprintf("Record<string, %s>", ts_type(s.element.record.fields[1].shape)) }
		if t := ts_type(s.element^); t != "" { return fmt.aprintf("(%s)[]", t) }
	}
	return ""
}
