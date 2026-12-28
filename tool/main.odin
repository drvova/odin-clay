// The program odin-clay: looks things up in the bindings of the Clay engine, builds programs with them and keeps the bindings in step with the engine.
// A package imports only packages below it, never one beside or above: `bind` and `translate` know nothing of each other, and what needs both is here.
package tool

import "bind"
import "translate"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

HELP :: `Odin for the Clay engine.

  odin-clay find WORDS...     what has these words in its name or description
  odin-clay show NAME...      all about a procedure, class, record or enumeration. Clay's own names work too: InstancedMesh.setMatrixAt
  odin-clay classes [WORD]    the names of the classes
  odin-clay build [PROJECT]   turns PROJECT\game into TypeScript for Clay. PROJECT is this folder unless given
      -source:game -output:odin -megabytes:16   another program of the project, with a memory of its own
      -checks       keeps Odin's checks of bounds and types
      -unaligned    numbers may lie at any address; slower
      -run          starts the project afterwards
      -old          builds even if the bindings are for another Clay
  odin-clay update [-force]   writes the bindings again if Clay has changed. "build" does it by itself
  odin-clay rules             how the bindings are to be used

What a new Clay does differently is told in clay\rules.txt, not in this program. "build" notices a change there.

"build" and "update" take -odin:PROGRAM and -clay:PROGRAM where these are not the usual ones.`

RULES :: `import "../odin-clay/clay", seen from the package that uses it, gives the engine to Odin.

- A class is a handle: clay.Mesh{} is none. A subclass goes where its parent is expected. The other way round ask first, clay.is_mesh(object), and then
  write clay.Mesh{object}. What a class has from its parents goes by the parent's name: object3d_set_position(mesh, at).
- mesh_new(...) makes one, mesh_material(m) reads a field, mesh_set_material(m, x) writes it. Changing a vector that was read changes nothing: set it.
- What may be left out has a default. Options go by pointer: &{roughness = 0.4}. A result that may be missing comes with an ok.
- A callback is a proc "contextless" whose first parameter is the data given with it. An event is connected in place:
  clay.humanoid_died_connect(h, heard, data).
- Texts, slices and pointers that come from Clay are overwritten after a while. Copy what is kept.
- clay.release(x) gives back a handle of something that is made again and again. Do not use it afterwards.
- Names of files ("assets/...") must be written out in the package that is built or in one that it imports by a path.
- An exported procedure named update, lateUpdate or fixedUpdate is called by Clay. An exported prepare runs while the program is built and cannot call
  the engine. Clay stops any call after two seconds.`

home: string // the folder of the toolkit, in which this program lies

Options :: struct {
	project, source, output, megabytes: string,
	odin, clay: string,
	checks, unaligned, run, old, force: bool,
}

main :: proc() {
	path, problem := os.get_executable_directory(context.allocator)
	if problem != nil { bind.fail("Cannot find the folder of this program") }
	home = strings.trim_right(path, "\\/")
	args := os.args[1:]
	if len(args) == 0 { fmt.println(HELP); return }
	words := args[1:]
	switch args[0] {
	case "find": if len(words) == 0 { bind.fail("Find what?") }; find(words)
	case "show": if len(words) == 0 { bind.fail("Show what?") }; for name in words { show(name) }
	case "classes": classes(words[0] if len(words) > 0 else "")
	case "build": build(options_of(words))
	case "update": o := options_of(words); if !update(o) { fmt.println("The bindings are those of", version_of(o)) }
	case "rules": fmt.println(RULES)
	case "bind", "link", "check": bind.run(args)
	case "translate": translate.run(args)
	case "help", "-help", "--help", "-h", "/?": fmt.println(HELP)
	case: bind.fail("There is no command", args[0], "\n\n" + HELP)
	}
}

options_of :: proc(words: []string) -> (o: Options) {
	o = {project = ".", source = "game", output = "odin", megabytes = "16"}
	o.odin = os.get_env("ODIN_EXE", context.allocator)
	if o.odin == "" { o.odin = `C:\tools\odin\dist\odin.exe` if os.exists(`C:\tools\odin\dist\odin.exe`) else "odin" }
	for word in words {
		if !strings.has_prefix(word, "-") { o.project = word; continue }
		at := strings.index_byte(word, ':')
		name, value := word if at < 0 else word[:at], "" if at < 0 else word[at + 1:]
		target: ^string
		flag: ^bool
		switch name {
		case "-source": target = &o.source
		case "-output": target = &o.output
		case "-megabytes": target = &o.megabytes
		case "-odin": target = &o.odin
		case "-clay": target = &o.clay
		case "-checks": flag = &o.checks
		case "-unaligned": flag = &o.unaligned
		case "-run": flag = &o.run
		case "-old": flag = &o.old
		case "-force": flag = &o.force
		case: bind.fail("There is no option", word)
		}
		if (target != nil) != (value != "") { bind.fail("Write", fmt.tprintf("%s:VALUE", name) if target != nil else name) }
		if target != nil { target^ = value } else { flag^ = true }
	}
	return
}

in_home :: proc(name: string) -> string { return fmt.aprintf("%s\\%s", home, name) }
self :: proc() -> string { return in_home("odin-clay.exe") }

// The usual `clay` is a script, which only the shell starts.
clay_command :: proc(o: Options, args: ..string) -> []string {
	out: [dynamic]string
	if o.clay != "" { append(&out, o.clay) } else { append(&out, "cmd", "/c", "clay") }
	append(&out, ..args)
	return out[:]
}

// Runs a program that writes where this one does, and stops with `wrong` if it fails.
must_run :: proc(command: []string, wrong: string, folder := "") {
	process, problem := os.process_start({command = command, working_dir = folder, stdout = os.stdout, stderr = os.stderr, stdin = os.stdin})
	if problem != nil { bind.fail("Cannot start", command[0]) }
	state, _ := os.process_wait(process)
	if state.exit_code != 0 { bind.fail(wrong) }
}

version_of :: proc(o: Options) -> string {
	state, out, _, problem := os.process_exec({command = clay_command(o, "--version")}, context.allocator)
	if problem != nil || state.exit_code != 0 { bind.fail("Cannot start Clay. Is it installed? -clay:PROGRAM names another place") }
	return strings.trim_space(string(out))
}

build :: proc(o: Options) {
	if !o.old { update(o) }
	project, wrong := os.get_absolute_path(o.project, context.allocator)
	if wrong != nil || !os.is_directory(project) { bind.fail("There is no folder", o.project) }
	project = strings.trim_right(project, "\\/")
	source, _ := strings.replace_all(o.source, "\\", "/")
	output, _ := strings.replace_all(o.output, "\\", "/")

	// Of this build alone, as others may run at the same time. It stays only when something fails.
	work := strings.clone(in_home(fmt.tprintf("build\\work_%d", os.get_pid())))
	os.make_directory_all(work)
	wasm := fmt.aprintf("%s\\program.wasm", work)
	command: [dynamic]string
	append(&command, o.odin, "build", fmt.aprintf("%s/%s", project, source), "-target:js_wasm32", fmt.aprintf("-out:%s", wasm), "-o:speed")
	// The checks more than double the code, and Clay's machine code has a limit: they are for finding mistakes.
	if !o.checks { append(&command, "-no-bounds-check", "-disable-assert", "-no-type-assert") }
	must_run(command[:], "The program does not compile")

	out := fmt.aprintf("%s/%s", project, output)
	clear(&command)
	append(&command, self(), "translate", wasm, out, o.megabytes)
	if prepares(fmt.tprintf("%s/%s", project, source)) {
		memory := fmt.aprintf("%s\\program.memory", work)
		must_run({"node", in_home("tool\\translate\\prepare.mjs"), wasm, memory}, "The program does not start")
		append(&command, memory)
	}
	if o.unaligned { append(&command, "-unaligned") }
	for file in files_in(out) { if strings.has_suffix(file.name, ".ts") { os.remove(file.fullpath) } }
	must_run(command[:], "The program cannot be translated")
	must_run({self(), "link", project, output, source, in_home("clay\\pieces.txt"), in_home("clay\\extra.txt")}, "The program cannot be joined to Clay")
	os.remove_all(work)
	if o.run { must_run(clay_command(o, "run"), "Clay stopped with an error", project) }
}

files_in :: proc(folder: string) -> []os.File_Info {
	files, _ := os.read_all_directory_by_path(folder, context.allocator)
	return files
}

// Whether the package exports `prepare`.
prepares :: proc(folder: string) -> bool {
	for file in files_in(folder) {
		if !strings.has_suffix(file.name, ".odin") { continue }
		text := bind.must_read(file.fullpath)
		for line in strings.split_lines_iterator(&text) { if strings.has_prefix(line, "prepare :: proc") || strings.has_prefix(line, "@(export) prepare ::") { return true } }
	}
	return false
}

sorted_keys :: proc(m: map[string]$T) -> []string {
	keys, _ := slice.map_keys(m)
	slice.sort(keys)
	return keys
}
