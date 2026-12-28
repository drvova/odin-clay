package tool

import "bind"
import "translate"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

// Writes the bindings again for the Clay that is installed. They are made in build\bindings and take the place of the old ones only after both
// compilers took all of them, so that a Clay that breaks something leaves the old ones as they were.

SIDES := [2]string{"client", "server"}
WRITTEN := []string{"api.odin", "pieces.txt", "missing.txt", "refused.txt", "sides.txt", "version.txt"}

Refusal :: struct { name, problem: string }

// Gives whether there was anything to do.
update :: proc(o: Options) -> bool {
	version := version_of(o)
	// The version, and a number for all else that the bindings come from.
	before, by := "", ""
	if text, problem := os.read_entire_file(in_home("clay\\version.txt"), context.allocator); problem == nil {
		lines := strings.split_lines(string(text))
		before = lines[0]
		if len(lines) > 1 { by = lines[1] }
	}
	if before == version && by == sources_now() && !o.force { return false }
	fmt.println("Writing the bindings for", version, fmt.tprintf("(they were for %s)", before) if before != "" && before != version else "(what makes them has changed)" if before != "" && by != sources_now() else "")

	new := in_home("build\\bindings")
	os.remove_all(new)
	os.make_directory_all(new)
	for file in ([]string{"extra.odin", "extra.txt", "refused.txt", "rules.txt"}) { copy_to(in_home(fmt.tprintf("clay\\%s", file)), fmt.tprintf("%s\\%s", new, file)) }
	labs: [2]string
	for side, i in SIDES { labs[i] = make_lab(side) }
	// Clay puts its declarations into each project that it checks.
	types := fmt.aprintf("%s\\.clay\\types", labs[0])
	if _, said, _, problem := os.process_exec({command = clay_command(o, "check"), working_dir = labs[0]}, context.allocator); problem != nil || !os.is_directory(types) { bind.fail(string(said), "\nClay does not write its declarations") }

	by_hand := make(map[string]bool)
	rest := bind.must_read(in_home("clay\\extra.txt"))
	for line in strings.split_lines_iterator(&rest) { if strings.has_prefix(line, "#piece ") { by_hand[line[7:]] = true } }
	elsewhere: [2][]string
	broken: [dynamic]string // of what is written by hand
	for {
		must_run({self(), "bind", types, new, fmt.tprintf("%s\\refused.txt", new), fmt.tprintf("%s\\rules.txt", new)}, "The declarations cannot be read")
		if uncompiled := try_odin(o, new); len(uncompiled) > 0 { refuse(new, uncompiled); continue }
		wrong: []Refusal
		elsewhere, wrong = try_all(o, new, labs)
		// Clay declares some things that its own compiler does not take. They are left out from now on.
		names: [dynamic]Refusal
		clear(&broken)
		for r in wrong {
			if by_hand[r.name] { append(&broken, r.name); fmt.println("This Clay does not take", r.name, "of clay\\extra.txt, which is written by hand:", r.problem); continue }
			append(&names, r)
		}
		if len(names) == 0 { break }
		refuse(new, names[:])
	}
	sides: strings.Builder
	for names, i in elsewhere { for name in names { fmt.sbprintln(&sides, name, SIDES[1 - i]) } }
	for name in broken { fmt.sbprintln(&sides, name, "neither") }
	bind.save(fmt.tprintf("%s\\sides.txt", new), strings.to_string(sides))
	bind.save(fmt.tprintf("%s\\version.txt", new), fmt.tprintf("%s\n%s\n", version, sources_now()))

	if before != "" {
		lost, all := report(entries_of(in_home("clay")), entries_of(new))
		if lost * 10 > all && !o.force { bind.fail("More than a tenth would be gone. The old bindings stay: see what clay\\rules.txt has to say differently for this Clay. -old builds with them, \"update -force\" takes the new ones") }
	}
	for file in WRITTEN { copy_to(fmt.tprintf("%s\\%s", new, file), in_home(fmt.tprintf("clay\\%s", file))) }
	os.remove_all(new)
	for lab in labs { os.remove_all(lab) }
	fmt.println("Clay was asked about every one:", len(elsewhere[0]), "calls only on a server,", len(elsewhere[1]), "only on a client")
	return true
}

// A newer generator may write the same declarations better.
@(private = "file")
GENERATOR := #load_directory("bind")

// Of the generator and of what is written by hand.
sources_now :: proc() -> string {
	sum: u64 = hash.fnv64a(nil)
	for file in GENERATOR { sum = hash.fnv64a(file.data, sum) }
	for file in ([]string{"extra.odin", "extra.txt", "rules.txt"}) { sum = hash.fnv64a(transmute([]u8)bind.must_read(in_home(fmt.tprintf("clay\\%s", file))), sum) }
	return fmt.aprintf("%x", sum)
}

// Leaves names out from now on, as a compiler does not take what was made of them.
refuse :: proc(folder: string, names: []Refusal) {
	path := fmt.aprintf("%s\\refused.txt", folder)
	before := bind.must_read(path)
	known := strings.fields(before)
	list: strings.Builder
	for r in names {
		name := r.name
		if slice.contains(known, name) { name = strings.concatenate({name, bind.BARE}) }
		if slice.contains(known, name) { bind.fail("Leaving out", r.name, "does not help:", r.problem) }
		fmt.println("Left out, as a compiler does not take it:", r.name, "-", r.problem)
		fmt.sbprintln(&list, name)
	}
	bind.save(path, fmt.tprintf("%s\n%s", strings.trim_space(before), strings.to_string(list)))
}

// Lets Odin compile the new package. Gives what of api.odin it does not take: "...api.odin(12:5) Error: what is wrong".
try_odin :: proc(o: Options, folder: string) -> []Refusal {
	state, _, said, problem := os.process_exec({command = {o.odin, "check", folder, "-no-entry-point", "-target:js_wasm32"}}, context.allocator)
	if problem != nil { bind.fail("Cannot start", o.odin) }
	if state.exit_code == 0 { return nil }
	MARK :: "api.odin("
	out: [dynamic]Refusal
	code := strings.split_lines(bind.must_read(fmt.tprintf("%s\\api.odin", folder)))
	rest := string(said)
	for line in strings.split_lines_iterator(&rest) {
		at := strings.index(line, MARK)
		wrong := strings.index(line, " Error: ")
		if at < 0 || wrong < at { continue }
		number, _ := strconv.parse_int(line[at + len(MARK):][:max(strings.index_byte(line[at + len(MARK):], ':'), 0)])
		if number < 1 || number > len(code) { continue }
		syntax := strings.contains(line, "Expected") // what is said after that may be wrong
		#reverse for l in code[:number] {
			colon := strings.index(l, " :: ")
			if colon <= 0 { continue }
			name := strings.trim_prefix(l[strings.last_index_any(l[:colon], " \t") + 1:colon], "raw_")
			if !slice.contains(names_of(out[:]), name) { append(&out, Refusal{name, line[wrong + len(" Error: "):]}) }
			break
		}
		if syntax { break }
	}
	if len(out) == 0 { bind.fail(string(said), "\nThe new bindings do not compile") }
	return out[:]
}

copy_to :: proc(from, to: string) { bind.save(to, bind.must_read(from)) }

// A project in which one side uses all of the bindings.
make_lab :: proc(side: string) -> string {
	lab := in_home(fmt.tprintf("build\\check_%s", side))
	os.remove_all(lab)
	for one in ([]string{"client", "server", "shared"}) { os.make_directory_all(fmt.tprintf("%s\\src\\%s", lab, one)) }
	copy_to(in_home("examples\\cube\\tsconfig.json"), fmt.tprintf("%s\\tsconfig.json", lab))
	bind.save(fmt.tprintf("%s\\clay.json", lab), `{ "title": "Check", "gameId": "odin-clay-check", "multiplayer": { "maxPlayers": 2, "port": 47190, "tickRate": 30, "connect": null } }`)
	for one in SIDES { bind.save(fmt.tprintf("%s\\src\\%s\\main.%s.ts", lab, one, one), `console.log("");`) }
	memory, _ := strings.replace_all(translate.MEMORY, "MOST_PAGES", "16")
	memory, _ = strings.replace_all(memory, "MOST_RING", "65536")
	bind.save(fmt.tprintf("%s\\src\\%s\\memory.ts", lab, side), memory)
	return lab
}

// Lets Clay compile every piece for each side. Gives the names that only the other side has, and what no side takes. The compiler names one mistake
// a file, and finds what is wrong with its own code only once the rest is out: so it is asked again, without those, until it is content.
try_all :: proc(o: Options, folder: string, labs: [2]string) -> (elsewhere: [2][]string, wrong: []Refusal) {
	lists := [2]string{fmt.aprintf("%s\\pieces.txt", folder), fmt.aprintf("%s\\extra.txt", folder)}
	users := users_of(lists[:])
	left: [2][dynamic]Refusal
	done: [2]bool
	for !done[0] || !done[1] {
		at_work: [2]os.Process
		for side, i in SIDES {
			if done[i] { continue }
			names: [dynamic]string
			for r in left[i] { append(&names, r.name) }
			skip := fmt.aprintf("%s\\skip.txt", labs[i])
			bind.save(skip, strings.join(names[:], "\n"))
			for file in files_in(fmt.tprintf("%s\\src\\%s", labs[i], side)) { if strings.has_prefix(file.name, "clay") { os.remove(file.fullpath) } } // of the time before
			must_run({self(), "check", fmt.aprintf("%s\\src\\%s", labs[i], side), skip, lists[0], lists[1]}, "The pieces cannot be linked")
			bind.save(fmt.tprintf("%s\\src\\%s\\main.%s.ts", labs[i], side, side), `import * as all from "./clay"; console.log(all.uniforms_new());`)
			said, problem := os.open(fmt.tprintf("%s\\said.txt", labs[i]), {.Write, .Create, .Trunc, .Inheritable})
			if problem != nil { bind.fail("Cannot write what Clay says") }
			at_work[i], problem = os.process_start({command = clay_command(o, "check"), working_dir = labs[i], stdout = said, stderr = said})
			if problem != nil { bind.fail("Cannot start Clay") }
			os.close(said)
		}
		for side, i in SIDES {
			if done[i] { continue }
			state, _ := os.process_wait(at_work[i])
			said := bind.must_read(fmt.tprintf("%s\\said.txt", labs[i]))
			found := refusals(said, fmt.tprintf("%s\\src\\%s", labs[i], side), users)
			if len(found) == 0 {
				if state.exit_code != 0 { bind.fail(said, "\nClay refuses the pieces, but names none") }
				done[i] = true
				continue
			}
			fresh := 0
			for r in found { if !slice.contains(names_of(left[i][:]), r.name) { append(&left[i], r); fresh += 1 } }
			if fresh == 0 { bind.fail(said, "\nLeaving pieces out does not help") }
		}
	}
	bad: [dynamic]Refusal
	for i in 0 ..< 2 {
		names: [dynamic]string
		for r in left[i] {
			there := strings.contains(r.problem, fmt.tprintf("is %s-only", SIDES[1 - i])) || strings.contains(r.problem, "server UserData")
			if there && !slice.contains(names_of(left[1 - i][:]), r.name) { append(&names, r.name); continue }
			if !slice.contains(names_of(bad[:]), r.name) { append(&bad, r) }
		}
		elsewhere[i] = names[:]
	}
	return elsewhere, bad[:]
}

names_of :: proc(list: []Refusal) -> []string {
	out := make([]string, len(list), context.temp_allocator)
	for r, i in list { out[i] = r.name }
	return out
}

// The pieces that use each module of Clay, and under the names of what stands inside pieces the piece.
users_of :: proc(lists: []string) -> map[string][dynamic]string {
	users := make(map[string][dynamic]string)
	for list in lists {
		rest := bind.must_read(list)
		name := ""
		for line in strings.split_lines_iterator(&rest) {
			if strings.has_prefix(line, "#piece ") { name = line[7:] }
			for start in ([]string{"function ", "const ", "class "}) {
				if inner := word_at(line, start); inner != "" && inner != name { users[inner] = make([dynamic]string); append(&users[inner], name) }
			}
			if !strings.has_prefix(line, "#use clay/") { continue }
			module := strings.fields(line)[1]
			if module not_in users { users[module] = make([dynamic]string) }
			if !slice.contains(users[module][:], name) { append(&users[module], name) }
		}
	}
	return users
}

// The name that comes after `start` at the beginning of a line.
word_at :: proc(line, start: string) -> string {
	if !strings.has_prefix(line, start) { return "" }
	length := 0
	for length < len(line) - len(start) && bind.is_word(line[len(start) + length]) { length += 1 }
	return line[len(start):][:length]
}

// Reads "src/client/clay3.ts:12:5: what is wrong" and "internal compiler error at .../clay3.ts:12:5".
refusals :: proc(said, folder: string, users: map[string][dynamic]string) -> []Refusal {
	INTERNAL :: "internal compiler error at "
	out: [dynamic]Refusal
	lines := strings.split_lines(said)
	for line, i in lines {
		internal := strings.has_prefix(line, INTERNAL)
		if !internal && !strings.has_prefix(line, "src/") { continue }
		end := strings.index(line, ".ts:")
		if end < 0 { continue }
		file := line[strings.last_index_any(line[:end], "/\\") + 1:end]
		places := strings.split_n(line[end + 4:], ":", 3)
		number, ok := strconv.parse_int(places[0])
		if !ok { continue }
		problem := strings.trim_space(places[2]) if len(places) == 3 else ""
		if internal { problem = fmt.aprintf("internal compiler error: %s", lines[i + 1] if i + 1 < len(lines) else "") }
		// A piece is named by the last line that begins a declaration. An import stands for all pieces that use the module.
		code := strings.split_lines(bind.must_read(fmt.tprintf("%s\\%s.ts", folder, file)))
		if number > len(code) { continue }
		if at := strings.index(code[number - 1], ` from "clay/`); at >= 0 && strings.has_prefix(code[number - 1], "import ") {
			module := code[number - 1][at + len(` from "`):]
			for name in users[module[:strings.index_byte(module, '"')]] { append(&out, Refusal{name, problem}) }
			continue
		}
		named: #reverse for l in code[:number] {
			for start in ([]string{"export function ", "export const ", "export class "}) {
				name := strings.trim_prefix(word_at(l, start), "odin_")
				if name == "" { continue }
				append(&out, Refusal{users[name][0] if name in users else name, problem})
				break named
			}
		}
	}
	return out[:]
}

// Says what the programs built so far may have to change for.
report :: proc(before, after: []Entry) -> (lost, all: int) {
	old, new := make(map[string]string), make(map[string]string)
	for e in before { old[e.name] = e.text }
	for e in after { new[e.name] = e.text }
	gone, changed, more := make(map[string]bool), make(map[string]bool), make(map[string]bool)
	for name, text in old { if name not_in new { gone[name] = true } else if new[name] != text { changed[name] = true } }
	for name in new { if name not_in old { more[name] = true } }
	print :: proc(what: string, names: []string) {
		MOST :: 40
		if len(names) == 0 { return }
		fmt.printf("%s (%d): %s%s\n", what, len(names), strings.join(names[:min(len(names), MOST)], ", "), " ..." if len(names) > MOST else "")
	}
	// What has gone and what is new with the same parameters, each only once, may be the same under another name.
	tail :: proc(text: string) -> string { at := strings.index(text, " :: "); return text[at:] if at > 0 else text }
	for name in sorted_keys(gone) {
		if !strings.contains(old[name], ":: proc") { continue }
		same, others := "", 0
		for other in more { if tail(new[other]) == tail(old[name]) { same = other; others += 1 } }
		for other in gone { if other != name && tail(old[other]) == tail(old[name]) { others += 1 } }
		if others == 1 { fmt.printf("Perhaps it has another name now. If so, add to clay\\rules.txt:  was %s => %s\n", name, same) }
	}
	print("Gone", sorted_keys(gone))
	print("Changed", sorted_keys(changed))
	print("New", sorted_keys(more))
	return len(gone), len(old)
}
