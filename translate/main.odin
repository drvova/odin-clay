// Turns a WebAssembly file that Odin made into TypeScript that the Clay engine compiles.
package translate

import "core:encoding/base64"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

RUNTIME :: #load("runtime.ts", string)
MEMORY :: #load("memory.ts", string)

plain_name :: proc(name: string) -> string {
	b: strings.Builder
	last: rune
	for c in name {
		letter := c if is_letter(c) else '_'
		if letter == '_' && last == '_' { continue }
		strings.write_rune(&b, letter)
		last = letter
		if strings.builder_len(b) > 60 { break }
	}
	return strings.trim_right(strings.to_string(b), "_")
}

exported_name :: proc(m: ^Module, function: int) -> string {
	for e in m.exports { if e.function == function { return e.name } }
	return ""
}

// An import may come from a file by its path, seen from the folder of the output; only the file's own name is in the code.
import_name :: proc(i: Import) -> string { return fmt.aprintf("%s_%s", plain_name(i.from[strings.last_index_byte(i.from, '/') + 1:]), i.name) }

function_name :: proc(m: ^Module, function: int) -> string {
	if function < len(m.imports) { return import_name(m.imports[function]) }
	if name := exported_name(m, function); name != "" { return name }
	return fmt.aprintf("f%d_%s", function, plain_name(m.functions[function - len(m.imports)].name))
}

signature_name :: proc(s: Signature) -> string {
	b: strings.Builder
	letter :: proc(k: Kind) -> string { return "w" if k == .I64 else "n" }
	for k in s.gives { strings.write_string(&b, letter(k)) }
	strings.write_byte(&b, '_')
	for k in s.takes { strings.write_string(&b, letter(k)) }
	return strings.to_string(b)
}

// Which functions the exports lead to. Of a program that has started already, what started it is not needed any more.
reached :: proc(m: ^Module, started: bool) -> []bool {
	START :: []string{"_start", "_end", "prepare"}
	list := make([]bool, len(m.functions))
	open: [dynamic]int
	reach :: proc(m: ^Module, list: []bool, open: ^[dynamic]int, function: int) {
		i := function - len(m.imports)
		if i >= 0 && !list[i] { list[i] = true; append(open, i) }
	}
	exports: [dynamic]Export
	for e in m.exports { if !started || !slice.contains(START, e.name) { append(&exports, e); reach(m, list, &open, e.function) } }
	m.exports = exports[:]
	table := false
	for len(open) > 0 {
		for it in m.functions[pop(&open)].code {
			if it.op == .Call { reach(m, list, &open, int(it.a)) }
			if it.op == .Call_Indirect && !table { table = true; for f in m.table { if f >= 0 { reach(m, list, &open, f) } } }
		}
	}
	return list
}

// The functions that are called by their place in the table, one list for each signature. runtime.ts calls them, and odin.ts, which knows them
// all, fills the lists.
write_tables :: proc(m: ^Module, used: []bool, calls, lists: ^strings.Builder) {
	done := make(map[string]bool)
	places := make([]int, len(m.table))
	for s in m.types {
		name := signature_name(s)
		if name in done { continue }
		done[name] = true
		list := make([dynamic]string)
		for f, i in m.table {
			if f < 0 || (f >= len(m.imports) && !used[f - len(m.imports)]) || signature_name(m.types[m.imports[f].type if f < len(m.imports) else m.functions[f - len(m.imports)].type]) != name { continue }
			places[i] = len(list)
			append(&list, function_name(m, f))
		}
		takes: [dynamic]string
		for k in s.takes { append(&takes, fmt.aprintf("a%d", len(takes))); if k == .I64 { append(&takes, fmt.aprintf("a%d", len(takes))) } }
		typed := make([]string, len(takes))
		for t, i in takes { typed[i] = fmt.aprintf("%s: number", t) }
		gives := len(s.gives) == 1
		result := "number" if gives else "void"
		fmt.sbprintf(calls, "export const table_%s: ((%s) => %s)[] = [];\n", name, strings.join(typed, ", "), result)
		fmt.sbprintf(calls, "export function call_%s(place: number%s%s): %s {{ %stable_%s[places[place]](%s); }}\n", name, ", " if len(typed) > 0 else "", strings.join(typed, ", "), result, "return " if gives else "", name, strings.join(takes[:], ", "))
		// A program may hold a call for which it has no function. As in WebAssembly, it fails only when it is reached.
		if len(list) > 0 { fmt.sbprintf(lists, "table_%s.push(%s);\n", name, strings.join(list[:], ", ")) }
	}
	fmt.sbprint(calls, "export const places: number[] = [")
	for p, i in places { fmt.sbprintf(calls, "%s%d", ", " if i > 0 else "", p) }
	fmt.sbprint(calls, "];\n")
}

// The functions so that each comes after those it calls; those that call one another in a circle stay together. Clay's files must not import
// one another in a circle.
in_order :: proc(m: ^Module, used: []bool) -> [][]int {
	Search :: struct { m: ^Module, number, lowest: []int, open: [dynamic]int, count: int, groups: [dynamic][]int }
	s := Search{m = m, number = make([]int, len(used)), lowest = make([]int, len(used))}
	visit :: proc(s: ^Search, f: int) { // Tarjan's strongly connected components
		s.count += 1
		s.number[f], s.lowest[f] = s.count, s.count
		append(&s.open, f)
		for it in s.m.functions[f].code {
			if it.op != .Call || int(it.a) < len(s.m.imports) { continue }
			g := int(it.a) - len(s.m.imports)
			if s.number[g] == 0 { visit(s, g) } else if s.number[g] < 0 { continue }
			s.lowest[f] = min(s.lowest[f], s.lowest[g])
		}
		if s.lowest[f] != s.number[f] { return }
		group: [dynamic]int
		for {
			g := pop(&s.open)
			append(&group, g)
			s.number[g] = -1
			s.lowest[g] = max(int)
			if g == f { break }
		}
		append(&s.groups, group[:])
	}
	for u, f in used { if u && s.number[f] == 0 { visit(&s, f) } }
	return s.groups[:]
}

// A file of the output, and in `home` which file each name comes from.
File :: struct { name: string, text: strings.Builder }

// Writes a file with the imports that its text needs.
finish :: proc(folder: string, f: ^File, home: map[string]string) {
	text := strings.to_string(f.text)
	needs := make(map[string][dynamic]string)
	seen := make(map[string]bool)
	for from := 0; from < len(text); {
		if text[from] == '"' { // a string, which has no quotes inside
			from += 1
			for text[from] != '"' { from += 1 }
			from += 1
			continue
		}
		if strings.has_prefix(text[from:], "//") {
			for from < len(text) && text[from] != '\n' { from += 1 }
			continue
		}
		to := from
		for to < len(text) && (is_letter(rune(text[to])) || text[to] == '_') { to += 1 }
		if to == from { from += 1; continue }
		name := text[from:to]
		member := from > 0 && text[from - 1] == '.'
		from = to
		if member || name in seen { continue }
		seen[name] = true
		// The helpers know nothing of the program, whatever its names are.
		if where_, ok := home[name]; ok && where_ != f.name && (f.name != "runtime" || where_ == "memory") {
			if where_ not_in needs { needs[where_] = {} }
			append(&needs[where_], name)
		}
	}
	b: strings.Builder
	fmt.sbprint(&b, "// Written by odin-clay: do not edit.\n")
	for from, names in needs {
		if strings.has_prefix(from, "host:") {
			module := from[5:]
			start := len(import_name({from = module}))
			for &n in names { n = fmt.aprintf("%s as %s", n[start:], n) }
			fmt.sbprintf(&b, "import {{ %s }} from \"./%s\";\n", strings.join(names[:], ", "), module)
		} else { fmt.sbprintf(&b, "import {{ %s }} from \"./%s\";\n", strings.join(names[:], ", "), from) }
	}
	strings.write_string(&b, text)
	path := fmt.tprintf("%s/%s.ts", folder, f.name)
	if os.write_entire_file(path, transmute([]u8)strings.to_string(b)) != nil { fail("Cannot write", path) }
}

// WebAssembly's memory starts empty, so runs of zeros are left out.
write_data :: proc(m: ^Module, b: ^strings.Builder) {
	fmt.sbprint(b, `const LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const values = new Uint8Array(128);
for (let i = 0; i < 64; i += 1) { values[LETTERS.charCodeAt(i)] = i; }
function fill(at: number, code: string): void {
    let to = at;
    for (let i = 0; i < code.length; i += 4) {
        const four = values[code.charCodeAt(i)] << 18 | values[code.charCodeAt(i + 1)] << 12 | values[code.charCodeAt(i + 2)] << 6 | values[code.charCodeAt(i + 3)];
        U8[to] = four >> 16;
        U8[to + 1] = four >> 8 & 255;
        U8[to + 2] = four & 255;
        to += 3;
    }
}
`)
	GAP :: 24
	for s in m.data {
		for from := 0; from < len(s.bytes); {
			if s.bytes[from] == 0 { from += 1; continue }
			to, zeros := from, 0
			for to < len(s.bytes) && zeros < GAP { zeros = zeros + 1 if s.bytes[to] == 0 else 0; to += 1 }
			to -= zeros
			whole := make([]u8, (to - from + 2) / 3 * 3)
			copy(whole, s.bytes[from:to])
			code, _ := base64.encode(whole)
			fmt.sbprintf(b, "fill(%d, \"%s\");\n", s.offset + from, code)
			from = to
		}
	}
}

// `args`: a word, FILE.wasm, FOLDER, MEGABYTES, [MEMORY.bin], [-unaligned]. Writes odin.ts and what it needs into the folder; the program can use that
// much memory. MEMORY.bin, from prepare.mjs, is the memory of a program that has started already. With -unaligned a number may lie at any address,
// which takes longer.
run :: proc(args: []string) {
	args := args
	unaligned := args[len(args) - 1] == "-unaligned"
	if unaligned { args = args[:len(args) - 1] }
	if len(args) < 4 { fail("The translation wants a file, a folder and a number of megabytes") }
	bytes, problem := os.read_entire_file(args[1], context.allocator)
	if problem != nil { fail("Cannot read", args[1]) }
	m := read_module(bytes)
	if unaligned { for &f in m.functions { for &it in f.code { if it.op >= .I32_Load && it.op <= .I64_Store32 { it.b = 0 } } } }
	megabytes, ok := strconv.parse_int(args[3])
	if !ok { fail("Not a number of megabytes:", args[3]) }
	if len(args) > 4 {
		memory, failed := os.read_entire_file(args[4], context.allocator)
		if failed != nil { fail("Cannot read", args[4]) }
		m.data = make([]Segment, 1)
		m.data[0] = {0, memory}
		m.pages = len(memory) / 65536
	}
	most := megabytes * 16
	if m.pages > most { fail("The program starts with", m.pages / 16, "megabytes: allow it more") }

	folder := args[2]
	os.make_directory(folder)
	home := make(map[string]string)
	exports_of :: proc(home: ^map[string]string, text, file: string) {
		rest := text
		for l in strings.split_lines_iterator(&rest) {
			for start in ([]string{"export function ", "export const "}) {
				if !strings.has_prefix(l, start) { continue }
				end := len(start)
				for end < len(l) && (is_letter(rune(l[end])) || l[end] == '_') { end += 1 }
				home[l[len(start):end]] = file
			}
		}
	}
	for i in m.imports { if i.from != "odin_env" { home[import_name(i)] = fmt.aprintf("host:%s", i.from) } }

	memory := File{name = "memory"}
	views, _ := strings.replace(MEMORY, "MOST_PAGES", fmt.tprint(most), -1)
	ring := 0
	for i in m.imports { if i.from == "clay" { ring = 4 * 1024 * 1024 } }
	views, _ = strings.replace(views, "MOST_RING", fmt.tprint(ring), 1)
	strings.write_string(&memory.text, views)
	exports_of(&home, views, memory.name)

	used := reached(&m, len(args) > 4)
	runtime, last := File{name = "runtime"}, File{name = "odin"}
	fmt.sbprint(&runtime.text, "// All that changes outside of memory.\nexport const state = { high: 0, left: 0, left_high: 0, pages: ", m.pages, sep = "")
	for g, i in m.globals {
		if g.kind == .I64 { fail("A global of 64 bits is not supported") }
		fmt.sbprintf(&runtime.text, ", g%d: %d", i, g.start)
	}
	helpers, _ := strings.replace(RUNTIME, "MOST_PAGES", fmt.tprint(most), -1)
	fmt.sbprint(&runtime.text, " };\n", helpers, "\n", sep = "")
	write_tables(&m, used, &runtime.text, &last.text)
	exports_of(&home, strings.to_string(runtime.text), runtime.name)

	// Clay turns a file into machine code as a whole or not at all, and refuses large ones.
	PART :: 48 * 1024
	parts: [dynamic]File
	count := 0
	alone := make([]u8, len(m.functions))
	for group in in_order(&m, used) {
		if len(parts) == 0 || strings.builder_len(parts[len(parts) - 1].text) > PART { append(&parts, File{name = fmt.aprintf("part%d", len(parts) + 1)}) }
		part := &parts[len(parts) - 1]
		for f in group {
			name := function_name(&m, f + len(m.imports))
			if name in home { fail("Call the export something else, the translation has that name itself:", name) }
			home[name] = part.name
			strings.write_string(&part.text, write_function(&m, &m.functions[f], name, never_returns_to(&m, f, alone)))
			count += 1
		}
	}
	write_data(&m, &last.text)
	for e in m.exports {
		if e.function < len(m.imports) { continue }
		name := function_name(&m, e.function)
		fmt.sbprintf(&last.text, "export {{ %s }} from \"./%s\";\n", name, home[name])
	}
	finish(folder, &memory, home)
	finish(folder, &runtime, home)
	for &p in parts { finish(folder, &p, home) }
	finish(folder, &last, home)
	fmt.println("Translated", count, "functions into", len(parts), "parts;", strings.builder_len(last.text) / 1024, "KB of data")
}
