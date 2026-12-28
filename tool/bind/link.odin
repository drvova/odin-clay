#+feature dynamic-literals
package bind

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

// Puts together what a program needs of the engine.

ANSWER_SIZE :: 128 // as in COMMON

COMMON :: `// Written by odin-clay: do not edit. How values go between Odin and Clay.
import { I32, RING, RING_SIZE, U8 } from "./memory";

export const U32 = new Uint32Array(U8.buffer);
export const NONE = -3.4028234663852886e38;
export const NONE_WHOLE = -2147483648;
// Where an answer of a known size goes. Odin copies it at once, before it asks for the next.
export const ANSWER = RING;
export const ANSWER_SIZE = 128;
let given = RING + ANSWER_SIZE;
// A place behind Odin's own memory for what goes to it. The places are used in turn.
export function room(size: number): number {
    if (size > RING_SIZE - ANSWER_SIZE) { throw new Error("That is too large to be given to Odin at once"); }
    if (given + size > RING + RING_SIZE) { given = RING + ANSWER_SIZE; }
    const at = given;
    given += Math.ceil(size / 16) * 16;
    return at;
}
export function put_text(value: string, at: number): void {
    const start = room(value.length * 3);
    let to = start;
    for (const letter of value) {
        const code = letter.length === 1 ? letter.charCodeAt(0) : (letter.charCodeAt(0) - 0xd7c0 << 10) + letter.charCodeAt(1) - 0xdc00;
        if (code < 0x80) { U8[to] = code; to += 1; continue; }
        const more = code < 0x800 ? 1 : code < 0x10000 ? 2 : 3;
        U8[to] = (more === 1 ? 0xc0 : more === 2 ? 0xe0 : 0xf0) | code >> more * 6;
        for (let k = 1; k <= more; k += 1) { U8[to + k] = 0x80 | code >> (more - k) * 6 & 0x3f; }
        to += more + 1;
    }
    I32[at >> 2] = start;
    I32[at + 4 >> 2] = to - start;
}
`

// What any piece may name without saying so.
OF_MEMORY := []string{"F32", "F64", "I8", "I16", "I32", "U8", "U16", "text"}
OF_ROOM := []string{"NONE", "NONE_WHOLE", "U32", "put_text", "room", "ANSWER"}
module_of_common :: proc(name: string) -> string { return "./memory" if slice.contains(OF_MEMORY, name) else "./clay_room" if slice.contains(OF_ROOM, name) else "" }

read_pieces :: proc(path: string) {
	rest := must_read(path)
	p: ^Piece
	code: strings.Builder
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, "#piece ") {
			if p != nil { p.code = strings.to_string(code) }
			code = {}
			p, _ = piece(line[7:])
			continue
		}
		if strings.has_prefix(line, "#use ") { w := strings.fields(line[5:]); append(&p.uses, Public{module = w[0], name = w[1], prefix = w[2]}); continue }
		if strings.has_prefix(line, "#need ") { append(&p.needs, line[6:]); continue }
		fmt.sbprintln(&code, line)
	}
	if p != nil { p.code = strings.to_string(code) }
}

ENDINGS := map[string][]string{"gltf" = {".glb", ".gltf"}, "texture" = {".png", ".jpg", ".jpeg", ".webp", ".ktx2"}, "audio" = {".wav", ".ogg", ".mp3", ".flac"}, "hdr" = {".hdr"}, "video" = {".mp4", ".webm"}}

// Names of files in the Odin code that the procedure may be asked for.
files_for :: proc(name: string, files: []string) -> []string {
	kind := ""
	for k in ENDINGS { if strings.contains(name, k) { kind = k } }
	if strings.contains(name, "rgbe") || strings.contains(name, "data_texture_loader") { kind = "hdr" } // that loader is what the ones for HDR extend
	out: [dynamic]string
	for f in files { if kind == "" { append(&out, f) } else { for e in ENDINGS[kind] { if strings.has_suffix(f, e) { append(&out, f) } } } }
	return out[:]
}

// Adds the names of files that the package in `folder` writes out, and those of the packages it imports by a path.
find_files :: proc(folder: string, seen, out: ^[dynamic]string) {
	if slice.contains(seen[:], folder) { return }
	append(seen, folder)
	entries, problem := os.read_all_directory_by_path(folder, context.allocator)
	if problem != nil { fail("Cannot read the folder", folder) }
	for e in entries {
		if !strings.has_suffix(e.name, ".odin") { continue }
		text := must_read(e.fullpath)
		lines := text
		for line in strings.split_lines_iterator(&lines) {
			if !strings.has_prefix(line, "import ") { continue }
			from := line[strings.index_byte(line, '"') + 1:]
			from = from[:strings.index_byte(from, '"')]
			if strings.contains(from, ":") { continue }
			path, wrong := os.clean_path(fmt.tprintf("%s/%s", folder, from), context.allocator)
			if wrong != nil { fail("Cannot follow the import of", from, "in", folder) }
			find_files(path, seen, out)
		}
		for {
			at := strings.index(text, "\"assets/")
			if at < 0 { break }
			text = text[at + 1:]
			end := strings.index_byte(text, '"')
			if !slice.contains(out[:], text[:end]) { append(out, text[:end]) }
			text = text[end + 1:]
		}
	}
}

put_piece :: proc(p: ^Piece, name: string, files: []string, out: ^strings.Builder) {
	lines := p.code
	for line in strings.split_lines_iterator(&lines) {
		if !strings.has_prefix(line, "#each ") { fmt.sbprintln(out, line); continue }
		param := strings.fields(line)[1]
		call := line[len("#each ") + len(param) + 1:]
		name_read := fmt.tprintf("text(%s, %s_count)", param, param)
		fmt.sbprintln(out, "    switch ($name) {")
		for f in files_for(name, files) { written, _ := strings.replace_all(call, name_read, fmt.tprintf("\"%s\"", f)); fmt.sbprintf(out, "        case \"%s\": {{ %s }}\n", f, written) }
		fmt.sbprintln(out, "        default: throw new Error(`The Odin code does not write out the name of the file ${$name}`);\n    }")
	}
}

DATA :: `declare module "three" { interface UserData { odin?: number[] } }
`

SHARED :: `// Written by odin-clay: do not edit. The messages of the Odin programs, and the numbers that they put on objects.
import { RemoteEvent, UnreliableRemoteEvent } from "clay/multiplayer";

export const sure = new RemoteEvent<(channel: number, numbers: number[], text: string) => void>("OdinSure");
export const loose = new UnreliableRemoteEvent<(channel: number, numbers: number[], text: string) => void>("OdinLoose");
`

// `lists` are files with pieces; a later one may use those of an earlier one.
link :: proc(project, output, source: string, lists: []string) {
	for l in lists { read_pieces(l) }
	out := fmt.aprintf("%s/%s", project, output)
	asked, needed: [dynamic]string
	program: [dynamic]Program_File
	entries, _ := os.read_all_directory_by_path(out, context.allocator)
	for e in entries {
		if !strings.has_suffix(e.name, ".ts") || strings.has_prefix(e.name, "clay") { continue }
		if !strings.contains(must_read(e.fullpath), "from \"./clay\";") { continue }
		f := read_program(e.fullpath)
		for n in f.imports.names[FROM_CLAY] { w := strings.fields(n)[0]; if !slice.contains(asked[:], w) { append(&asked, w) } }
		for n in f.needs { if !slice.contains(needed[:], n) { append(&needed, n) } }
		append(&program, f)
	}
	if len(program) == 0 { return }
	slice.sort(asked[:])
	slice.sort(needed[:])
	files, seen: [dynamic]string
	find_files(fmt.aprintf("%s/%s", project, source), &seen, &files)
	slice.sort(files[:])
	up := strings.repeat("../", strings.count(strings.trim_suffix(output, "/"), "/") + 1)
	online := strings.contains(must_read(fmt.tprintf("%s/clay.json", project)), "\"multiplayer\"")
	home, needs_shared := put_together(asked[:], needed[:], files[:], out, fmt.aprintf("%ssrc/shared/odin", up) if online else "")
	if needs_shared { save(fmt.tprintf("%s/src/shared/odin.ts", project), SHARED + "\n" + DATA) }
	for &f in program { write_program(&f, home) }
	fmt.println("Bound", len(asked), "functions for the engine and", len(files), "files; the other calls go straight to it")
}

// What a piece declares: its first words, and what a table brings with it.
declared :: proc(p: ^Piece) -> []string {
	out: [dynamic]string
	rest := p.code
	for line in strings.split_lines_iterator(&rest) {
		for start in ([]string{"const ", "function ", "class "}) {
			if !strings.has_prefix(line, start) { continue }
			end := len(start)
			for end < len(line) && is_word(line[end]) { end += 1 }
			append(&out, line[len(start):end])
		}
	}
	return out[:]
}
uses_word :: proc(code, word: string) -> bool {
	rest := code
	for {
		at := strings.index(rest, word)
		if at < 0 { return false }
		if (at == 0 || !is_word(rest[at - 1])) && (at + len(word) >= len(rest) || !is_word(rest[at + len(word)])) { return true }
		rest = rest[at + len(word):]
	}
}

// Writes clay.ts, which shows all that is asked for, clay_room.ts and as many files clay1.ts ... with the pieces as Clay takes to turn them into
// machine code. Gives whether the pieces need `shared`: a file in src/shared, the only place in a multiplayer project for messages and for what
// objects carry. It is "" in other projects. `direct`: pieces that the program names itself. `home` tells which file declares a name.
put_together :: proc(asked, direct, files: []string, folder, shared: string) -> (home: map[string]int, needs_shared: bool) {
	PART :: 40 * 1024
	order: [dynamic]^Piece
	visit :: proc(name: string, order: ^[dynamic]^Piece) {
		if strings.has_prefix(name, "runtime:") || name == "room" || name == "ANSWER" || name == "put_text" || name == "shared" { return }
		p, ok := pieces[name]
		if !ok { fail("Nothing carries out", name, "- is it in clay\\pieces.txt or clay\\extra.txt?") }
		if slice.contains(order[:], p) { return }
		for n in p.needs { visit(n, order) }
		if !slice.contains(order[:], p) { append(order, p) }
	}
	for name in asked { visit(name, &order) }
	for name in direct { visit(name, &order) }
	needed := make(map[string]bool)
	for name in direct { needed[name] = true }
	for p in order { for n in p.needs { needed[n] = true } }
	// Clay's compiler mixes a function up with one of its own that has the same name, such as player_load_character.
	inside :: proc(name: string) -> string { return fmt.aprintf("odin_%s", name) }

	Part :: struct { body: strings.Builder, imports: map[string][dynamic]string }
	add :: proc(part: ^Part, module, text: string) {
		if module not_in part.imports { part.imports[module] = make([dynamic]string) }
		if !slice.contains(part.imports[module][:], text) { append(&part.imports[module], text) }
	}
	parts: [dynamic]Part
	home = make(map[string]int)
	shown := make(map[int][dynamic]string)
	for p in order {
		text: strings.Builder
		put_piece(p, p.name, files, &text)
		code := strings.to_string(text)
		renamed := slice.contains(asked, p.name) && !needed[p.name]
		if renamed { code, renamed = strings.replace(code, fmt.tprintf("function %s(", p.name), fmt.tprintf("function %s(", inside(p.name)), 1) }
		if len(parts) == 0 || strings.builder_len(parts[len(parts) - 1].body) + len(code) > PART { append(&parts, Part{imports = make(map[string][dynamic]string)}) }
		at := len(parts) - 1
		part := &parts[at]
		for u in p.uses {
			if u.module == "-" { continue }
			add(part, shared if u.module == "SHARED" else u.module, u.name if u.name == u.prefix else fmt.aprintf("%s as %s", u.name, u.prefix))
		}
		for n in p.needs {
			if n == "shared" && shared != "" { needs_shared = true; add(part, shared, "") }
			if strings.has_prefix(n, "runtime:") { add(part, "./runtime", n[8:]) }
			if q, ok := pieces[n]; ok { for d in declared(q) { if home[d] != at && uses_word(code, d) { add(part, fmt.aprintf("./clay%d", home[d] + 1), d) } } }
		}
		for d in declared(p) { home[d] = at }
		if slice.contains(asked, p.name) { if at not_in shown { shown[at] = make([dynamic]string) }; append(&shown[at], fmt.aprintf("%s as %s", inside(p.name), p.name) if renamed else p.name) }
		for line in strings.split_lines_iterator(&code) {
			for start in ([]string{"const ", "function ", "class "}) { if strings.has_prefix(line, start) { strings.write_string(&part.body, "export "); break } }
			fmt.sbprintln(&part.body, line)
		}
	}
	index: strings.Builder
	fmt.sbprintln(&index, "// Written by odin-clay: do not edit. What the Odin program asks of Clay.")
	for &part, i in parts {
		body := strings.to_string(part.body)
		for name in OF_MEMORY { if uses_word(body, name) { add(&part, "./memory", name) } }
		for name in OF_ROOM { if uses_word(body, name) { add(&part, "./clay_room", name) } }
		out: strings.Builder
		fmt.sbprintln(&out, "// Written by odin-clay: do not edit.")
		modules, _ := slice.map_keys(part.imports)
		slice.sort(modules)
		for m in modules {
			names := make([dynamic]string)
			for n in part.imports[m] { if n != "" { append(&names, n) } }
			if len(names) == 0 { fmt.sbprintf(&out, "import \"%s\";\n", m) } else { fmt.sbprintf(&out, "import {{ %s }} from \"%s\";\n", strings.join(names[:], ", "), m) }
		}
		fmt.sbprint(&out, "\n", body, sep = "")
		save(fmt.tprintf("%s/clay%d.ts", folder, i + 1), strings.to_string(out))
		if len(shown[i]) > 0 { fmt.sbprintf(&index, "export {{ %s }} from \"./clay%d\";\n", strings.join(shown[i][:], ", "), i + 1) }
	}
	save(fmt.tprintf("%s/clay_room.ts", folder), fmt.tprint(COMMON, "\n" + DATA if shared == "" else "", sep = ""))
	save(fmt.tprintf("%s/clay.ts", folder), strings.to_string(index))
	return
}

// Lets every piece be linked, so that `clay check` can find those that its compiler does not take. `skip` names pieces to leave out, with all
// that need them: the compiler looks at some things only once nothing else is wrong.
check :: proc(output: string, lists, skip: []string) {
	for l in lists { read_pieces(l) }
	asked: [dynamic]string
	calls := make(map[string]bool)
	left := make(map[string]bool)
	for name in skip { left[name] = true }
	for found := true; found; {
		found = false
		for p in piece_order { if !left[p.name] { for n in p.needs { if left[n] { left[p.name], found = true, true } } } }
	}
	for p in piece_order {
		if left[p.name] { continue }
		for n in p.needs { if strings.has_prefix(n, "runtime:") { calls[n[8:]] = true } }
		append(&asked, p.name)
	}
	put_together(asked[:], {}, {"assets/a.glb", "assets/a.png", "assets/a.wav", "assets/a.hdr", "assets/a.mp4"}, output, "../shared/odin")
	save(fmt.tprintf("%s/../shared/odin.ts", output), SHARED + "\n" + DATA)
	runtime: strings.Builder
	for name in calls {
		takes := strings.count(name[strings.last_index_byte(name, '_') + 1:], "n")
		params := make([]string, takes)
		for &q, i in params { q = fmt.aprintf("a%d: number", i) }
		gives := strings.has_prefix(name, "call_n")
		fmt.sbprintf(&runtime, "export function %s(place: number%s%s): %s {{ %s }}\n", name, ", " if takes > 0 else "", strings.join(params, ", "), "number" if gives else "void", "return place;" if gives else "")
	}
	save(fmt.tprintf("%s/runtime.ts", output), strings.to_string(runtime))
}
