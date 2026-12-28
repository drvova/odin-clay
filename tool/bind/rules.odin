package bind

import "core:fmt"
import "core:strings"

// What is known about Clay in particular, from clay\\rules.txt. That file explains itself; what a new Clay does differently belongs there, not here.

// The modules, in the order in which names are given away. A prefix keeps the names of one apart from those of others.
Part :: struct { module, prefix: string }
Swap :: struct { from, to: string }

parts: [dynamic]Part
math_folder: string // where the classes that go by value are declared
wholes, doubles: [dynamic]string // names of numbers; with a star, their endings
types: map[string]^Type // taken for what the declarations say
swaps, renamed: [dynamic]Swap

read_rules :: proc(path: string) {
	rest := must_read(path)
	number := 0
	for line in strings.split_lines_iterator(&rest) {
		number += 1
		rule := strings.trim_space(line)
		if rule == "" || rule[0] == '#' { continue }
		words := strings.fields(rule)
		after := strings.trim_space(rule[len(words[0]):])
		wrong := false
		switch words[0] {
		case "part":
			if wrong = len(words) < 2 || len(words) > 3; !wrong { append(&parts, Part{"" if words[1] == "-" else words[1], words[2] if len(words) == 3 else ""}) }
		case "math": if wrong = len(words) != 2; !wrong { math_folder = words[1] }
		case "whole": append(&wholes, ..words[1:])
		case "double": append(&doubles, ..words[1:])
		case "type", "read", "was":
			arrow := strings.index(after, " => ")
			if arrow < 0 { wrong = true; break }
			from, to := strings.trim_space(after[:arrow]), strings.trim_space(after[arrow + 4:])
			switch words[0] {
			case "read": append(&swaps, Swap{from, to})
			case "was": append(&renamed, Swap{from, to})
			case "type":
				r := Reader{file = path, tokens = split(to), scope = scope_named("")}
				types[from] = read_type(&r)
				wrong = r.broken != "" || peek(&r).kind != .End
			}
		case: wrong = true
		}
		if wrong { fail(fmt.tprintf("%s(%d): this is no rule: %s", path, number, rule)) }
	}
}

named_by :: proc(name: string, list: []string) -> bool {
	for l in list { if name == l || (l[0] == '*' && strings.has_suffix(name, l[1:])) { return true } }
	return false
}
