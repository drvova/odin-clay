package bind

import "core:fmt"
import "core:strconv"
import "core:strings"

// Writes calls of the engine straight into the translated program where a piece is no more than one statement, so that no function stands between.

// What such a piece does. Each parameter stands in `body` once at most: what is handed over may be long, and is not to be reckoned twice.
Direct :: struct { params: []string, body: string, gives: bool }

direct_of :: proc(p: ^Piece) -> (d: Direct, ok: bool) {
	for n in p.needs { if n == "shared" { return } } // only the pieces' own files import that
	code := strings.trim_space(p.code)
	start := fmt.tprintf("function %s(", p.name)
	if !strings.has_prefix(code, start) || strings.contains_rune(code, '\n') || !strings.has_suffix(code, "; }") { return }
	end := strings.index_byte(code, ')')
	open := strings.index(code, " { ")
	if open < end { return }
	params := make([dynamic]string)
	for typed in strings.split(code[len(start):end], ", ", context.temp_allocator) { if typed != "" { append(&params, typed[:strings.index_byte(typed, ':')]) } }
	d = {params = params[:], body = code[open + 3:len(code) - 3]}
	if strings.has_prefix(d.body, "return ") { d.gives, d.body = true, d.body[len("return "):] }
	if strings.contains_rune(d.body, ';') || strings.contains(d.body, "=>") { return }
	for param in d.params {
		count := 0
		for from := 0; from < len(d.body); { word, _, next := next_word(d.body, from); if word == param { count += 1 }; from = next }
		if count > 1 { return }
	}
	return d, true
}

// The next name in the code that stands for a value: no member, key or text. `next` is where to go on, `at` where the name begins.
next_word :: proc(code: string, from: int) -> (word: string, at, next: int) {
	at = from
	for at < len(code) {
		if code[at] == '"' { at += 1; for code[at] != '"' { at += 1 }; at += 1; continue }
		if !is_word(code[at]) { at += 1; continue }
		next = at
		for next < len(code) && is_word(code[next]) { next += 1 }
		if (at == 0 || code[at - 1] != '.') && (next == len(code) || code[next] != ':') { return code[at:next], at, next }
		at = next
	}
	return "", at, at
}

// The place of the bracket that closes the one at `open`, or -1, and what is between them, parted at its commas.
between_brackets :: proc(code: string, open: int) -> (close: int, list: []string) {
	parts := make([dynamic]string)
	depth, start := 0, open + 1
	for i := open; i < len(code); i += 1 {
		switch code[i] {
		case '(', '[', '{': depth += 1
		case ',': if depth == 1 { append(&parts, strings.trim_space(code[start:i])); start = i + 1 }
		case ')', ']', '}':
			depth -= 1
			if depth > 0 { continue }
			if last := strings.trim_space(code[start:i]); last != "" { append(&parts, last) }
			return i, parts[:]
		}
	}
	return -1, nil
}

// The names that a module gives to a file, in the order in which they were asked for.
Imports :: struct { order: [dynamic]string, names: map[string][dynamic]string }
import_from :: proc(to: ^Imports, module, name: string) {
	if module not_in to.names { append(&to.order, module); to.names[module] = make([dynamic]string) }
	for n in to.names[module] { if n == name { return } }
	append(&to.names[module], name)
}

// A file of the translated program. `needs`: the pieces that its lines name themselves.
Program_File :: struct { path, body: string, imports: Imports, needs: [dynamic]string }

HEADER :: "// Written by odin-clay: do not edit.\n"
FROM_CLAY :: "./clay"

// Reads the file and puts in the calls. What it still imports from FROM_CLAY are the functions that are left.
read_program :: proc(path: string) -> (f: Program_File) {
	f.path = path
	text := strings.trim_prefix(must_read(path), HEADER)
	aliases := make(map[string]string)
	for strings.has_prefix(text, "import {") {
		line, _ := strings.split_lines_iterator(&text)
		module := line[strings.index_byte(line, '"') + 1:strings.last_index_byte(line, '"')]
		for part in strings.split(line[len("import {"):strings.index_byte(line, '}')], ",") {
			name := strings.trim_space(part)
			if module == FROM_CLAY { aliases[name[strings.last_index_byte(name, ' ') + 1:]] = name } else { import_from(&f.imports, module, name) }
		}
	}
	body: strings.Builder
	for line in strings.split_lines_iterator(&text) {
		// The translator gives every call a line of its own: `name(...);` or `place = name(...);`.
		start := strings.last_index_byte(line, '\t') + 1
		if at := strings.index(line, " = "); at >= 0 { start = at + 3 }
		word, at, end := next_word(line, start)
		if at == start && word in aliases && end < len(line) && line[end] == '(' {
			close, given := between_brackets(line, end)
			p := pieces[strings.fields(aliases[word], context.temp_allocator)[0]]
			if d, ok := direct_of(p); ok && line[close + 1:] == ";" && len(given) == len(d.params) {
				fmt.sbprintln(&body, line[:start], put_in(&f, p, d, given), ";", sep = "")
				continue
			}
		}
		fmt.sbprintln(&body, line)
	}
	f.body = strings.to_string(body)
	for alias, name in aliases { if uses_word(f.body, alias) { import_from(&f.imports, FROM_CLAY, name) } }
	return
}

// The statement of the piece with what the program gives for its parameters.
put_in :: proc(f: ^Program_File, p: ^Piece, d: Direct, given: []string) -> string {
	out: strings.Builder
	from := 0
	words: for {
		word, at, next := next_word(d.body, from)
		strings.write_string(&out, d.body[from:at])
		if word == "" { break }
		from = next
		for param, i in d.params {
			if word != param { continue }
			// Clay's compiler refuses to compare two numbers that are written out.
			if known, ok := strconv.parse_int(given[i], 10); ok {
				if rest := d.body[from:]; strings.has_prefix(rest, " !== 0") || strings.has_prefix(rest, " === 0") {
					strings.write_string(&out, "true" if (known != 0) == (rest[1] == '!') else "false")
					from += len(" !== 0")
					continue words
				}
			}
			strings.write_string(&out, whole(given[i]))
			continue words
		}
		for u in p.uses {
			if u.module == "-" || u.prefix != word { continue }
			// The program calls its own functions of the engine clay_..., so what Clay itself calls so gets another name here.
			name := fmt.aprintf("$%s", word[5:]) if strings.has_prefix(word, "clay_") else word
			import_from(&f.imports, u.module, u.name if u.name == name else fmt.aprintf("%s as %s", u.name, name))
			strings.write_string(&out, name)
			continue words
		}
		if module := module_of_common(word); module != "" { import_from(&f.imports, module, word) }
		strings.write_string(&out, word)
	}
	for n in p.needs { append(&f.needs, n) }
	return strings.to_string(out)
}

// Brackets around what is more than a name, a number or already in brackets.
whole :: proc(value: string) -> string {
	if value[0] == '(' { if close, _ := between_brackets(value, 0); close == len(value) - 1 { return value } }
	for i in 0 ..< len(value) { if !is_word(value[i]) && value[i] != '.' { return fmt.aprintf("(%s)", value) } }
	return value
}

// `home`: which of the files clay1.ts ... declares a name.
write_program :: proc(f: ^Program_File, home: map[string]int) {
	for n in f.needs {
		if strings.has_prefix(n, "runtime:") { if uses_word(f.body, n[8:]) { import_from(&f.imports, "./runtime", n[8:]) }; continue }
		if p, ok := pieces[n]; ok { for d in declared(p) { if uses_word(f.body, d) { import_from(&f.imports, fmt.aprintf("./clay%d", home[d] + 1), d) } } }
	}
	out: strings.Builder
	strings.write_string(&out, HEADER)
	for module in f.imports.order { fmt.sbprintf(&out, "import {{ %s }} from \"%s\";\n", strings.join(f.imports.names[module][:], ", "), module) }
	strings.write_string(&out, f.body)
	save(f.path, strings.to_string(out))
}
