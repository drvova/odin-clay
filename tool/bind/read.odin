package bind

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

// Reads TypeScript declarations: all that can stand in a .d.ts file, though types that Odin could not express anyway become Other.

Token_Kind :: enum { End, Word, Text, Number, Mark }
Token :: struct { kind: Token_Kind, text, doc: string } // doc: a comment /** of one line */ right before

Type_Kind :: enum { Other, Name, Union, Both, Array, Func, Object, Text, Number, Truth, Of, Part } // Both: A & B. Of: typeof a constant. Part: A["b"]
Type :: struct {
	kind:    Type_Kind,
	name:    string, // of a Name; the value of a Text, Number or Truth
	from:    string, // import("from").name
	scope:   ^Scope, // where a Name is looked up
	args:    []^Type, // of a Name, the members of a Union, the element of an Array
	func:    ^Func,
	members: []Member,
}
Param :: struct { name: string, type: ^Type, optional, rest: bool }
Generic :: struct { name: string, limit, default: ^Type }
Func :: struct { params: []Param, gives: ^Type, generics: []Generic }
Member_Kind :: enum { Property, Method, Getter, Setter, New }
Member :: struct { kind: Member_Kind, name, doc: string, type: ^Type, func: ^Func, optional, readonly, static, hidden: bool }
Decl_Kind :: enum { Class, Interface, Alias, Const, Function, Namespace }
Decl :: struct { kind: Decl_Kind, name, doc: string, scope: ^Scope, generics: []Generic, extends, type: ^Type, func: ^Func, members: []Member, abstract, exported: bool }

Alias :: struct { from, name: string }
Scope :: struct { name: string, ambient: bool, decls: map[string][dynamic]^Decl, order: [dynamic]string, aliases: map[string]Alias, exported_aliases: [dynamic]string, stars: [dynamic]string }

scopes: map[string]^Scope
paths: map[string]string // of tsconfig.json: a module, perhaps with a star at its end, and its file

scope_named :: proc(name: string) -> ^Scope {
	if s, ok := scopes[name]; ok { return s }
	s := new(Scope)
	s.name = name
	scopes[name] = s
	return s
}

is_word :: proc(c: u8) -> bool { return c == '_' || c == '$' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c >= 128 }

split :: proc(text: string) -> []Token {
	out: [dynamic]Token
	doc: string
	for i := 0; i < len(text); {
		c := text[i]
		rest := text[i:]
		switch {
		case c == ' ' || c == '\n' || c == '\r' || c == '\t': i += 1; continue
		case strings.has_prefix(rest, "//"):
			end := strings.index_byte(rest, '\n')
			i = len(text) if end < 0 else i + end
			continue
		case strings.has_prefix(rest, "/*"):
			end := strings.index(rest, "*/")
			if end < 0 { i = len(text); continue }
			comment := rest[:end]
			doc = strings.trim_space(comment[3:]) if strings.has_prefix(comment, "/**") && !strings.contains(comment, "\n") else ""
			i += end + 2
			continue
		case c == '"' || c == '\'' || c == '`':
			end := i + 1
			for end < len(text) && text[end] != c { end += 2 if text[end] == '\\' else 1 }
			append(&out, Token{.Text, text[i + 1:min(end, len(text))], doc})
			i = end + 1
		case c >= '0' && c <= '9':
			end := i
			for end < len(text) && (is_word(text[end]) || text[end] == '.') { end += 1 }
			append(&out, Token{.Number, text[i:end], doc})
			i = end
		case is_word(c) || c == '#':
			end := i + 1
			for end < len(text) && is_word(text[end]) { end += 1 }
			append(&out, Token{.Word, text[i:end], doc})
			i = end
		case:
			n := 1
			for long in ([]string{"...", "=>"}) { if strings.has_prefix(rest, long) { n = len(long); break } }
			append(&out, Token{.Mark, rest[:n], doc})
			i += n
		}
		doc = ""
	}
	append(&out, Token{kind = .End})
	return out[:]
}

// `broken` says what could not be read. Until somebody clears it, the end seems to be reached and every bracket closed, so that all that is being read
// comes to an end by itself; `recover` then goes on behind the member or statement that it was in.
Reader :: struct { file: string, tokens: []Token, at: int, scope: ^Scope, broken: string }

peek :: proc(r: ^Reader, ahead := 0) -> Token { return Token{} if r.broken != "" else r.tokens[min(r.at + ahead, len(r.tokens) - 1)] }
next :: proc(r: ^Reader) -> Token { t := peek(r); if t.kind == .End { expect(r, "more") }; r.at += 1; return t }
// Whether a mark or word stands `ahead`; texts never match.
is :: proc(r: ^Reader, text: string, ahead := 0) -> bool { t := peek(r, ahead); return t.kind != .Text && t.text == text }
take :: proc(r: ^Reader, text: string) -> bool { if r.broken != "" { return text == "}" || text == ")" || text == "]" || text == ">" }; if is(r, text) { r.at += 1; return true }; return false }
expect :: proc(r: ^Reader, text: string) {
	if take(r, text) || r.broken != "" { return }
	around := make([dynamic]string)
	for t in r.tokens[max(0, r.at - 12):min(len(r.tokens), r.at + 6)] { append(&around, t.text) }
	r.broken = fmt.aprintf("cannot be read: %s expected at %q in %s", text, peek(r).text, strings.join(around[:], " "))
}
// Leaves out what began at `start`, as it cannot be read. Gives its name, as far as that can be told, and why.
recover :: proc(r: ^Reader, start: int, statement: bool) -> (name, why: string) {
	why = r.broken
	r.broken = ""
	for t in r.tokens[start:] {
		if t.kind == .Mark || t.kind == .End { break }
		switch t.text {
		case "export", "declare", "default", "abstract", "async", "class", "interface", "type", "const", "let", "var", "function", "enum", "namespace": if statement { continue }
		case "private", "protected", "public", "static", "readonly", "get", "set", "override": if !statement { continue }
		}
		name = t.text
		break
	}
	depth := 0
	for r.at = start; r.at < len(r.tokens) - 1; r.at += 1 {
		t := r.tokens[r.at]
		if t.kind != .Mark { continue }
		switch t.text {
		case "{", "(", "[": depth += 1
		case "}", ")", "]":
			depth -= 1
			if depth < 0 { return } // of what is around it
			if depth == 0 && t.text == "}" && statement { r.at += 1; return }
		case ";": if depth == 0 { r.at += 1; return }
		}
	}
	return
}

plain :: proc(kind: Type_Kind, name := "") -> ^Type { t := new(Type); t.kind, t.name = kind, name; return t }

read_type :: proc(r: ^Reader) -> ^Type {
	take(r, "|")
	parts: [dynamic]^Type
	for {
		take(r, "&")
		t := read_postfix(r)
		if is(r, "&") {
			both: [dynamic]^Type
			append(&both, t)
			for take(r, "&") { append(&both, read_postfix(r)) }
			t = plain(.Both)
			t.args = both[:]
		}
		append(&parts, t)
		if !take(r, "|") { break }
	}
	t := parts[0]
	if len(parts) > 1 { t = plain(.Union); t.args = parts[:] }
	if take(r, "extends") {
		// A condition: T extends U ? A : B
		read_type(r)
		expect(r, "?")
		read_type(r)
		expect(r, ":")
		read_type(r)
		return plain(.Other)
	}
	return t
}

ANY :: "*" // of a group of constants: any of them
read_postfix :: proc(r: ^Reader) -> ^Type {
	t := read_primary(r)
	for is(r, "[") {
		r.at += 1
		if take(r, "]") {
			of := t
			t = plain(.Array)
			t.args = make([]^Type, 1)
			t.args[0] = of
		} else {
			index := read_type(r)
			expect(r, "]")
			if t.kind == .Name && index.kind == .Text { of := t; t = plain(.Part, index.name); t.args = slice.clone([]^Type{of}) } else if t.kind == .Of && t.args == nil { t.args = slice.clone([]^Type{plain(.Text, ANY)}) } else { t = plain(.Other) }
		}
	}
	return t
}

read_primary :: proc(r: ^Reader) -> ^Type {
	t := peek(r)
	#partial switch t.kind {
	case .Text: r.at += 1; return plain(.Text, t.text)
	case .Number: r.at += 1; return plain(.Number, t.text)
	case .Mark:
		switch t.text {
		case "-": r.at += 1; return plain(.Number, fmt.aprintf("-%s", next(r).text))
		case "{": return read_object(r)
		case "[":
			r.at += 1
			for !take(r, "]") {
				take(r, "...")
				if peek(r).kind == .Word && (is(r, ":", 1) || (is(r, "?", 1) && is(r, ":", 2))) { r.at += 1; take(r, "?"); expect(r, ":") }
				read_type(r)
				take(r, "?")
				take(r, ",")
			}
			return plain(.Other)
		case "(":
			if is(r, ")", 1) || is(r, "...", 1) || (peek(r, 1).kind == .Word && (is(r, ":", 2) || is(r, ",", 2) || (is(r, "?", 2) && is(r, ":", 3)) || (is(r, ")", 2) && is(r, "=>", 3)))) { return read_arrow(r) }
			r.at += 1
			inner := read_type(r)
			expect(r, ")")
			return inner
		case "<": return read_arrow(r)
		}
	case .Word:
		r.at += 1
		switch t.text {
		case "readonly": return read_postfix(r)
		case "keyof", "infer", "unique": read_postfix(r); return plain(.Other)
		case "asserts": read_type(r); return plain(.Other)
		case "new": read_arrow(r); return plain(.Other)
		case "true", "false": return plain(.Truth, t.text)
		case "typeof":
			of := plain(.Of, next(r).text)
			of.scope = r.scope
			if of.name == "import" {
				expect(r, "(")
				of.from = module_of(r, next(r).text)
				expect(r, ")")
				if !take(r, ".") { return plain(.Other) }
				of.name = next(r).text
			}
			if take(r, ".") {
				of.args = slice.clone([]^Type{plain(.Text, next(r).text)})
				if is(r, ".") { of = plain(.Other); for take(r, ".") { r.at += 1 } }
			}
			return of
		}
		if is(r, "is") && peek(r, 1).kind == .Word { r.at += 1; read_type(r); return plain(.Name, "boolean") }
		name := plain(.Name, t.text)
		name.scope = r.scope
		if t.text == "import" {
			expect(r, "(")
			name.from = module_of(r, next(r).text)
			expect(r, ")")
			expect(r, ".")
			name.name = next(r).text
		}
		for take(r, ".") { name.name = fmt.aprintf("%s.%s", name.name, next(r).text) }
		if take(r, "<") {
			args: [dynamic]^Type
			for !take(r, ">") { append(&args, read_type(r)); take(r, ",") }
			name.args = args[:]
		}
		return name
	}
	expect(r, "a type")
	return plain(.Other)
}

read_generics :: proc(r: ^Reader) -> []Generic {
	if !take(r, "<") { return nil }
	out: [dynamic]Generic
	for !take(r, ">") {
		take(r, "const")
		g := Generic{name = next(r).text}
		if take(r, "extends") { g.limit = read_type(r) }
		if take(r, "=") { g.default = read_type(r) }
		append(&out, g)
		take(r, ",")
	}
	return out[:]
}

// From the parameters on; `mark` stands before the result.
read_func :: proc(r: ^Reader, mark: string) -> ^Func {
	f := new(Func)
	f.generics = read_generics(r)
	expect(r, "(")
	params: [dynamic]Param
	for !take(r, ")") {
		for is(r, "private") || is(r, "readonly") || is(r, "public") || is(r, "protected") { if peek(r, 1).kind != .Word { break }; r.at += 1 }
		p := Param{rest = take(r, "...")}
		p.name = next(r).text
		p.optional = take(r, "?")
		p.type = read_type(r) if take(r, ":") else plain(.Other)
		if !take(r, ",") && !is(r, ")") { expect(r, "another parameter") }
		append(&params, p)
	}
	f.params = params[:]
	f.gives = read_type(r) if take(r, mark) else plain(.Name, "void")
	return f
}
read_arrow :: proc(r: ^Reader) -> ^Type {
	t := plain(.Func)
	t.func = read_func(r, "=>")
	return t
}
read_object :: proc(r: ^Reader) -> ^Type {
	t := plain(.Object)
	t.members = read_members(r)
	return t
}

read_members :: proc(r: ^Reader) -> []Member {
	expect(r, "{")
	out: [dynamic]Member
	for !take(r, "}") {
		if peek(r).kind == .End { expect(r, "}"); break }
		if take(r, ";") || take(r, ",") { continue }
		m := Member{doc = peek(r).doc}
		start := r.at
		defer if r.broken != "" {
			// It stays as something unknown, so that nobody takes the rest for all there is.
			name, why := recover(r, start, false)
			append(&out, Member{name = name, type = plain(.Other, why)})
		}
		for peek(r).kind == .Word && !is(r, "(", 1) && !is(r, ":", 1) && !is(r, "?", 1) && !is(r, ";", 1) && !is(r, "<", 1) && !is(r, "=", 1) {
			switch peek(r).text {
			case "private", "protected": m.hidden = true
			case "static": m.static = true
			case "readonly": m.readonly = true
			case "get": m.kind = .Getter
			case "set": m.kind = .Setter
			case "declare", "abstract", "public", "override":
			case: expect(r, "a member")
			}
			r.at += 1
		}
		if take(r, "-") || take(r, "+") { take(r, "readonly") }
		if is(r, "[") { // an index, a mapped type or a symbol
			depth := 0
			for { t := next(r); if t.kind == .End { expect(r, "]"); break }; if t.kind == .Mark { if t.text == "[" { depth += 1 }; if t.text == "]" { depth -= 1 } }; if depth == 0 { break } }
			if take(r, "-") || take(r, "+") {}
			take(r, "?")
			if is(r, "(") { read_func(r, ":") } else if take(r, ":") { read_type(r) }
			continue
		}
		if is(r, "(") || is(r, "<") { read_func(r, ":"); continue } // can itself be called
		name := next(r)
		m.name = name.text
		if name.kind == .Mark { r.at -= 1; expect(r, "a member") }
		m.optional = take(r, "?")
		take(r, "!")
		if is(r, "(") || is(r, "<") {
			m.func = read_func(r, ":")
			switch {
			case name.kind == .Word && (m.name == "constructor" || (m.name == "new")): m.kind = .New
			case m.kind == .Getter: m.type = m.func.gives
			case m.kind == .Setter: m.type = m.func.params[0].type
			case: m.kind = .Method
			}
		} else if take(r, ":") { m.type = read_type(r) } else if take(r, "=") { m.type = read_primary(r) } else { m.type = plain(.Other) }
		if !is(r, ";") && !is(r, ",") && !is(r, "}") { expect(r, "the end of a member") } // or it was only half understood
		if r.broken != "" { continue }
		if strings.has_prefix(m.name, "#") || strings.has_prefix(m.name, "__") { m.hidden = true }
		append(&out, m)
	}
	return out[:]
}

// The scope a module's name stands for: a file for relative names and those of tsconfig.json, else `declare module`.
module_of :: proc(r: ^Reader, name: string) -> string {
	if strings.has_prefix(name, ".") {
		joined, _ := filepath.join({filepath.dir(r.file), name}, context.allocator)
		return file_scope(joined)
	}
	if r != nil && r.file == "" { return name }
	if file, ok := paths[name]; ok { return file_scope(file) }
	for from, to in paths { if strings.has_suffix(from, "*") && strings.has_prefix(name, from[:len(from) - 1]) { joined, _ := strings.replace(to, "*", name[len(from) - 1:], 1); return file_scope(joined) } }
	return name
}
file_scope :: proc(path: string) -> string {
	clean, _ := filepath.clean(path, context.allocator)
	clean, _ = strings.replace_all(clean, "\\", "/")
	for end in ([]string{".d.ts", ".js"}) { clean = strings.trim_suffix(clean, end) }
	return fmt.aprintf("file:%s", clean)
}

add :: proc(r: ^Reader, d: ^Decl) {
	d.scope = r.scope
	if d.name not_in r.scope.decls { r.scope.decls[d.name] = make([dynamic]^Decl); append(&r.scope.order, d.name) }
	append(&r.scope.decls[d.name], d)
}

// A list { A, type B as C } and where it is from, if it says so.
read_names :: proc(r: ^Reader, exported: bool) {
	Pair :: struct { theirs, ours: string }
	names: [dynamic]Pair
	expect(r, "{")
	for !take(r, "}") {
		if is(r, "type") && peek(r, 1).kind == .Word && !is(r, "as", 1) { r.at += 1 }
		p := Pair{theirs = next(r).text}
		p.ours = next(r).text if take(r, "as") else p.theirs
		append(&names, p)
		take(r, ",")
	}
	from := module_of(r, next(r).text) if take(r, "from") else ""
	for p in names {
		if from == "" && p.theirs == p.ours { append(&r.scope.exported_aliases, p.ours); continue }
		r.scope.aliases[p.ours] = Alias{from if from != "" else r.scope.name, p.theirs}
		if exported { append(&r.scope.exported_aliases, p.ours) }
	}
}

read_statement :: proc(r: ^Reader) -> (made: ^Decl) {
	start := r.at
	made = read_whole_statement(r)
	if r.broken == "" { return }
	name, why := recover(r, start, true)
	lose(name if name != "" else "something", why)
	return nil
}
read_whole_statement :: proc(r: ^Reader) -> (made: ^Decl) {
	doc := peek(r).doc
	exported, abstract := false, false
	for {
		if take(r, "export") { exported = true; continue }
		if take(r, "declare") || take(r, "async") { continue }
		if is(r, "abstract") && is(r, "class", 1) { r.at += 1; abstract = true; continue }
		if take(r, "default") { exported = true; if !is(r, "class") && !is(r, "function") { read_type(r); return nil }; continue }
		break
	}
	word := peek(r)
	if take(r, ";") { return nil }
	if exported && take(r, "*") {
		if take(r, "as") { r.at += 1 }
		expect(r, "from")
		append(&r.scope.stars, module_of(r, next(r).text))
		return nil
	}
	if exported && is(r, "type") && is(r, "{", 1) { r.at += 1 }
	if exported && is(r, "{") { read_names(r, true); return nil }
	if exported && take(r, "=") { r.at += 1; return nil }
	r.at += 1
	d := new(Decl)
	d.doc, d.abstract, d.exported = doc, abstract, exported
	switch word.text {
	case "import":
		take(r, "type")
		if peek(r).kind == .Text { r.at += 1; return nil }
		if is(r, "{") { read_names(r, false); return nil }
		if take(r, "*") { expect(r, "as"); r.at += 1 } else { r.at += 1; if take(r, ",") { read_names(r, false); return nil } }
		expect(r, "from")
		r.at += 1
		return nil
	case "module", "global":
		outer := r.scope
		if word.text == "module" { r.scope = scope_named(next(r).text); r.scope.ambient = true } else { r.scope = scope_named("") }
		if take(r, "{") { for !take(r, "}") { if peek(r).kind == .End { expect(r, "}"); break }; read_statement(r) } }
		r.scope = outer
		return nil
	case "namespace":
		d.kind, d.name = .Namespace, next(r).text
		members: [dynamic]Member
		inner := r.scope
		hidden := Scope{name = fmt.aprintf("%s.%s", inner.name, d.name)}
		expect(r, "{")
		for !take(r, "}") {
			if peek(r).kind == .End { expect(r, "}"); break }
			at := r.scope
			r.scope = &hidden
			inside := read_statement(r)
			r.scope = at
			if inside == nil { continue }
			#partial switch inside.kind {
			case .Function: append(&members, Member{kind = .Method, name = inside.name, func = inside.func, doc = inside.doc})
			case .Const: append(&members, Member{kind = .Property, name = inside.name, type = inside.type, readonly = !inside.abstract, doc = inside.doc})
			case .Namespace: t := plain(.Object); t.members = inside.members; append(&members, Member{kind = .Property, name = inside.name, type = t, readonly = true})
			case: inside.scope = inner; add(r, inside)
			}
		}
		set_scope(members[:], inner)
		d.members = members[:]
	case "class", "interface":
		d.kind = .Class if word.text == "class" else .Interface
		d.name = next(r).text
		d.generics = read_generics(r)
		if take(r, "extends") { d.extends = read_postfix(r); for take(r, ",") { read_postfix(r) } }
		if take(r, "implements") { read_postfix(r); for take(r, ",") { read_postfix(r) } }
		d.members = read_members(r)
	case "type":
		d.kind, d.name = .Alias, next(r).text
		d.generics = read_generics(r)
		expect(r, "=")
		d.type = read_type(r)
	case "const", "let", "var":
		d.kind, d.name = .Const, next(r).text
		d.abstract = word.text != "const" // can be set
		if take(r, ":") { d.type = read_type(r) } else if take(r, "=") { d.type = read_type(r) } else { d.type = plain(.Other) }
		if take(r, "=") { read_type(r) }
	case "function":
		d.kind, d.name = .Function, next(r).text
		d.func = read_func(r, ":")
	case "enum":
		d.kind, d.name = .Const, next(r).text
		members: [dynamic]Member
		expect(r, "{")
		for !take(r, "}") { m := Member{name = next(r).text, readonly = true}; if take(r, "=") { m.type = read_primary(r) }; append(&members, m); take(r, ",") }
		d.type = plain(.Object)
		d.type.members = members[:]
	case: r.at -= 1; expect(r, "a declaration")
	}
	add(r, d)
	return d
}

// What stands in a namespace is looked up in the module around it.
set_scope :: proc(members: []Member, scope: ^Scope) {
	fix :: proc(t: ^Type, scope: ^Scope) {
		if t == nil { return }
		if t.scope != nil { t.scope = scope }
		for a in t.args { fix(a, scope) }
		if t.func != nil { for p in t.func.params { fix(p.type, scope) }; fix(t.func.gives, scope) }
		set_scope(t.members, scope)
	}
	for m in members { fix(m.type, scope); if m.func != nil { for p in m.func.params { fix(p.type, scope) }; fix(m.func.gives, scope) } }
}

swapped :: proc(text: string) -> string {
	out := text
	for s in swaps { out, _ = strings.replace_all(out, s.from, s.to) }
	return out
}

read_declarations :: proc(types_folder: string) {
	folder := os.get_absolute_path(types_folder, context.allocator) or_else types_folder // files are known by their whole paths
	Config :: struct { compilerOptions: struct { paths: map[string][]string } }
	config: Config
	text := must_read(filepath.join({folder, "tsconfig.json"}, context.allocator) or_else "")
	if problem := json.unmarshal(transmute([]u8)text, &config); problem != nil { fail("tsconfig.json cannot be read:", problem) }
	for name, to in config.compilerOptions.paths { paths[name] = filepath.join({folder, to[0]}, context.allocator) or_else "" }
	walk :: proc(folder: string) {
		entries, problem := os.read_all_directory_by_path(folder, context.allocator)
		if problem != nil { fail("Cannot read the folder", folder) }
		for e in entries {
			if e.type == .Directory { walk(e.fullpath); continue }
			if !strings.has_suffix(e.name, ".d.ts") || e.name == "lib.d.ts" { continue }
			r := Reader{file = e.fullpath, tokens = split(swapped(must_read(e.fullpath)))}
			// A file without an import or export of its own speaks for everybody.
			global := true
			depth := 0
			for t in r.tokens {
				if t.kind == .Mark && t.text == "{" { depth += 1 }
				if t.kind == .Mark && t.text == "}" { depth -= 1 }
				if depth == 0 && t.kind == .Word && (t.text == "export" || t.text == "import") { global = false; break }
			}
			r.scope = scope_named("" if global else file_scope(e.fullpath))
			if global { r.scope.ambient = true }
			for peek(&r).kind != .End { read_statement(&r) }
		}
	}
	walk(folder)
}

must_read :: proc(path: string) -> string {
	bytes, problem := os.read_entire_file(path, context.allocator)
	if problem != nil { fail("Cannot read", path) }
	return string(bytes)
}
fail :: proc(what: ..any) -> ! {
	fmt.eprintln(..what)
	os.exit(1)
}
