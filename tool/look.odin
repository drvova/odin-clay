package tool

import "bind"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

// Reads the bindings and answers what is in them.

Kind :: enum { Procedure, Class, Record, Enum, Other }
Entry :: struct {
	name, text, doc: string, // text: the declaration without what stands inside a procedure
	class: string, // whose section it stands in
	parent: string, // of a class
	kind: Kind,
	side: string, // "server" or "client": where alone it can be called; "neither" if this Clay does not take it
}

entries_of :: proc(folder: string) -> []Entry {
	if !os.exists(fmt.tprintf("%s\\api.odin", folder)) { bind.fail("There are no bindings yet: odin-clay update writes them from the Clay that is installed") }
	out: [dynamic]Entry
	sides := make(map[string]string)
	if text, problem := os.read_entire_file(fmt.tprintf("%s\\sides.txt", folder), context.allocator); problem == nil {
		rest := string(text)
		for line in strings.split_lines_iterator(&rest) { if w := strings.fields(line); len(w) == 2 { sides[w[0]] = w[1] } }
	}
	for file in ([]string{"api.odin", "extra.odin"}) {
		rest := bind.must_read(fmt.tprintf("%s\\%s", folder, file))
		doc: [dynamic]string
		class := ""
		hidden := false
		for line in strings.split_lines_iterator(&rest) {
			if strings.has_prefix(line, "//") { append(&doc, strings.trim_space(line[2:])); continue }
			if strings.has_prefix(line, "@(private") { hidden = true; continue }
			colon := strings.index(line, " :: ")
			if colon <= 0 || strings.contains_any(line[:colon], " \t(#@/") {
				if line == "" { class = "" }
				clear(&doc)
				// What follows a hidden line is the table of the engine's own procedures.
				if strings.has_prefix(line, "foreign engine {") { for l in strings.split_lines_iterator(&rest) { if l == "}" { break } }; hidden = false }
				continue
			}
			e := Entry{name = line[:colon], doc = strings.join(doc[:], " "), class = class, side = sides[line[:colon]]}
			clear(&doc)
			value := line[colon + 4:]
			switch {
			case strings.has_prefix(value, "struct"):
				e.kind = .Record
				if strings.has_prefix(value, "struct { using as_") { e.kind = .Class; e.parent = strings.trim_suffix(value[strings.index(value, ": ") + 2:], " }") }
				if strings.has_prefix(value, "struct { handle: i32 }") { e.kind = .Class }
				if e.kind == .Class { class = e.name; e.class = "" }
				e.text = whole(line, &rest)
			case strings.has_prefix(value, "union"): e.kind = .Record; e.text = whole(line, &rest)
			case strings.has_prefix(value, "enum"): e.kind = .Enum; e.text = whole(line, &rest)
			case strings.contains(value, "proc \"contextless\" ("):
				e.kind = .Procedure
				e.text = fmt.aprintf("%s :: proc%s", e.name, head(value[strings.index(value, "proc \"contextless\"") + len("proc \"contextless\""):]))
				if strings.has_suffix(line, "{") { for l in strings.split_lines_iterator(&rest) { if l == "}" { break } } }
			case: e.kind = .Other; e.text = whole(line, &rest)
			}
			if !hidden { append(&out, e) }
			hidden = false
		}
	}
	return out[:]
}

// A declaration to its closing brace.
whole :: proc(line: string, rest: ^string) -> string {
	if !strings.has_suffix(line, "{") { return line }
	b: strings.Builder
	fmt.sbprint(&b, line)
	for l in strings.split_lines_iterator(rest) { fmt.sbprintf(&b, "\n%s", l); if l == "}" { break } }
	return strings.to_string(b)
}

// What a procedure takes and gives, from the bracket on.
head :: proc(text: string) -> string {
	depth := 0
	for c, i in text {
		switch c {
		case '(': depth += 1
		case ')': depth -= 1
		case '{': if depth == 0 { return strings.trim_right_space(text[:i]) }
		}
	}
	return text
}

is_part :: proc(text, word: string) -> bool { return strings.contains(strings.to_lower(text, context.temp_allocator), word) }

line_of :: proc(e: Entry) -> string {
	text := e.text
	if e.kind == .Class { text = fmt.aprintf("%s: class%s", e.name, fmt.tprintf(", a kind of %s", e.parent) if e.parent != "" else "") }
	if (e.kind == .Record || e.kind == .Enum) && len(text) > 160 { text = fmt.aprintf("%s: %s", e.name, "record" if e.kind == .Record else "enumeration") }
	return fmt.aprintf("%s%s", text, fmt.tprintf("   [%s]", where_of(e)) if e.side != "" else "")
}

where_of :: proc(e: Entry) -> string { return "not with this Clay" if e.side == "neither" else fmt.aprintf("only on a %s", e.side) }

FOUND :: 30

find :: proc(words: []string) {
	parts: [dynamic]string
	for word in words { for part in strings.fields(spoken(word)) { append(&parts, part) } }
	Hit :: struct { entry: Entry, score, missed: int }
	hits: [dynamic]Hit
	fewest := len(parts)
	for e in entries_of(in_home("clay")) {
		// Where a word is found counts: in the name, then in the description, then among the parameters.
		score, missed := 0, 0
		name := spoken(e.name)
		for part in parts {
			switch {
			case slice.contains(strings.fields(name, context.temp_allocator), part): score += 100
			case strings.contains(name, part): score += 60
			case is_part(e.doc, part): score += 20
			case is_part(e.text, part): score += 5
			case: missed += 1
			}
		}
		if missed == len(parts) { continue }
		fewest = min(fewest, missed)
		if e.kind == .Class { score += 30 }
		append(&hits, Hit{e, score * 100 - len(e.name), missed})
	}
	left := left_out(parts[:])
	if fewest > 0 && len(left) > 0 { clear(&hits) }
	for i := 0; i < len(hits); { if hits[i].missed > fewest { ordered_remove(&hits, i) } else { i += 1 } }
	if fewest > 0 && len(hits) > 0 { fmt.println("Nothing has all of these words. The nearest:") }
	slice.stable_sort_by(hits[:], proc(a, b: Hit) -> bool { return a.score > b.score })
	for h, i in hits {
		if i == FOUND { fmt.println("...", len(hits) - FOUND, "more: add a word"); break }
		fmt.println(line_of(h.entry))
		if h.entry.doc != "" { fmt.println("    ", shortened(h.entry.doc, 160), sep = "") }
	}
	if len(hits) == 0 && len(left) == 0 { bind.fail("Nothing has any of these words") }
	for l, i in left { if i == 0 { fmt.println("\nNot in the bindings:") }; if i == 10 { fmt.println("...", len(left) - 10, "more"); break }; fmt.println(" ", l) }
}

shortened :: proc(text: string, most: int) -> string {
	if len(text) <= most { return text }
	end := strings.last_index_byte(text[:most], ' ')
	return fmt.aprintf("%s ...", text[:end if end > 0 else most])
}

// "InstancedMesh.setMatrixAt" and "instanced_mesh_set_matrix_at" are both "instanced mesh set matrix at".
spoken :: proc(name: string) -> string {
	b: strings.Builder
	for part, i in strings.split(name, ".", context.temp_allocator) { if i > 0 { strings.write_byte(&b, ' ') }; strings.write_string(&b, bind.snake(part)) }
	out, _ := strings.replace_all(strings.to_string(b), "_", " ")
	return out
}

left_out :: proc(parts: []string) -> []string {
	out: [dynamic]string
	rest := bind.must_read(in_home("clay\\missing.txt"))
	for line in strings.split_lines_iterator(&rest) {
		colon := strings.index(line, ": ")
		if colon < 0 { continue }
		name, all := spoken(line[:colon]), true
		for part in parts { if !strings.contains(name, part) { all = false } }
		if all { append(&out, line) }
	}
	return out[:]
}

show :: proc(asked: string) {
	list := entries_of(in_home("clay"))
	wanted := spoken(asked)
	found := false
	for exact in ([]bool{true, false}) {
		for e in list {
			if found && !exact { break }
			if e.name != asked if exact else spoken(e.name) != wanted { continue }
			found = true
			show_entry(e, list)
		}
		if found { return }
	}
	left := left_out(strings.fields(wanted))
	for l in left { fmt.println("Not in the bindings:", l) }
	if len(left) == 0 { fmt.println("There is no", asked, "by that name."); find({asked}) }
}

show_entry :: proc(e: Entry, list: []Entry) {
	if e.doc != "" { fmt.println("//", e.doc) }
	if e.kind != .Class {
		fmt.println(e.text)
		if e.side != "" { fmt.println("//", where_of(e)) }
		shown: [dynamic]string
		append(&shown, e.name)
		show_records(e.text, list, &shown)
		fmt.println()
		return
	}
	fmt.println(line_of(e))
	kinds: [dynamic]string
	for other in list { if other.parent == e.name { append(&kinds, other.name) } }
	if len(kinds) > 0 { fmt.println("// Kinds of it:", strings.join(kinds[:], ", ")) }
	setters := make(map[string]string)
	for m in list {
		if m.class != e.name || !strings.contains(m.name, "_set_") { continue }
		field, _ := strings.replace(m.name, "_set_", "_", 1)
		setters[field] = m.name
	}
	settled := make(map[string]bool)
	for m in list {
		if m.class != e.name || settled[m.name] { continue }
		fmt.print("  ", line_of(m), sep = "")
		// A field is one line: what reads it, and the name of what writes it.
		if set, ok := setters[m.name]; ok && !strings.contains(m.text, ",") { fmt.printf("   and %s", set); settled[set] = true }
		if m.doc != "" { fmt.print("   //", shortened(m.doc, 110)) }
		fmt.println()
	}
	if e.parent != "" { fmt.println("  and all of", e.parent) }
	fmt.println()
}

// The records and enumerations that a declaration speaks of, each once.
show_records :: proc(text: string, list: []Entry, shown: ^[dynamic]string) {
	for e in list {
		if (e.kind != .Record && e.kind != .Enum) || slice.contains(shown[:], e.name) || !bind.uses_word(text, e.name) { continue }
		append(shown, e.name)
		fmt.println(e.text)
		if e.kind == .Record { show_records(e.text, list, shown) }
	}
}

classes :: proc(word: string) {
	small := strings.to_lower(word)
	for e in entries_of(in_home("clay")) { if e.kind == .Class && is_part(e.name, small) { fmt.println(line_of(e)) } }
}
