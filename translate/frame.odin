package translate

import "core:math"

// Odin keeps the arrays and records of a procedure in memory, below the stack pointer, and Clay takes four times as long to read a number there as
// in a list. Where the address of such a frame never leaves its function, nobody else can reach what stands in it, and a list of the function's
// own does the same. This finds out whether that is so: it follows the address through locals, blocks and loops, and gives up at whatever it does
// not understand.

Frame_Memory :: struct {
	code:    []Instruction, // that of the function, without the stack pointer
	within:  []bool,        // which instructions reach the frame
	doubles: bool,          // the list holds f64, one for 8 bytes; otherwise i32, one for 4
	length:  int,
}

// What a value may come from: the address of the frame, anything else, or, as both bits, either. Nothing: not reached yet.
@(private = "file")
Origin :: distinct u8
@(private = "file")
PLAIN :: Origin(1)
@(private = "file")
FRAME :: Origin(2)

// Where the frame begins in place of its address in memory. An address is compared with 0, so it must not be 0; no other data stands this low.
@(private = "file")
BEGIN :: 16
@(private = "file")
MOST_BYTES :: 32 * 1024

@(private = "file")
Scope :: struct { op: Op, loop, height: int, gives: bool, entry, after: []Origin, result: Origin, reached: bool }

@(private = "file")
Walk :: struct {
	m:       ^Module,
	f:       ^Function,
	code:    []Instruction,
	within:  []bool,
	base:    int, // the instruction that gives the address of the frame
	size:    int,
	locals:  []Origin,
	stack:   [dynamic]Origin,
	scopes:  [dynamic]Scope,
	loops:   [dynamic][]Origin, // what the locals are where each loop begins
	grew:    bool,
	refused: bool,
	doubles, wholes, not_numbers: bool,
}

// The stack pointer is the first global of what Odin's linker writes.
@(private = "file")
STACK :: 0

frame_memory :: proc(m: ^Module, f: ^Function, alone: bool) -> (Frame_Memory, bool) {
	if !alone { return {}, false }
	w := Walk{m = m, f = f, base = -1}
	w.code = make([]Instruction, len(f.code))
	copy(w.code, f.code)
	sets := 0
	for it, i in f.code {
		if it.op == .Global_Get && it.a == STACK {
			if w.base >= 0 || f.code[i + 1].op != .I32_Const || f.code[i + 2].op != .I32_Sub { return {}, false }
			w.base, w.size = i + 2, int(f.code[i + 1].a)
			w.code[i], w.code[i + 1], w.code[i + 2] = {op = .Nop}, {op = .Nop}, {op = .I32_Const, a = BEGIN}
		}
		if it.op == .Global_Set && it.a == STACK {
			// First down to the frame, later up by as much. Anything else asks for more memory on the way.
			sets += 1
			if w.base < 0 || (sets > 1 && (f.code[i - 1].op != .I32_Add || f.code[i - 2].op != .I32_Const || int(f.code[i - 2].a) != w.size)) { return {}, false }
			w.code[i] = {op = .Drop}
		}
	}
	if w.base < 0 || w.size <= 0 || w.size > MOST_BYTES { return {}, false }
	w.within = make([]bool, len(w.code))
	for {
		w.grew = false
		follow(&w)
		if w.refused { return {}, false }
		if !w.grew { break }
	}
	if (w.doubles && (w.wholes || w.not_numbers)) { return {}, false }
	any := false
	for b in w.within { any ||= b }
	return {w.code, w.within, w.doubles, (BEGIN + w.size + 7) / (8 if w.doubles else 4)}, any
}

// Whether a call of the function can never lead back to it and then go on in it. `known`: 0 not asked yet, 1 being asked, 2 yes, 3 no.
never_returns_to :: proc(m: ^Module, function: int, known: []u8) -> bool {
	if known[function] != 0 { return known[function] == 2 }
	known[function] = 1
	alone := true
	code := m.functions[function].code
	for it, i in code {
		if (it.op == .Call || it.op == .Call_Indirect) && code[i + 1].op == .Unreachable { continue } // it stops the program
		#partial switch it.op {
		case .Call_Indirect: alone = false
		case .Call:
			goal := int(it.a)
			if goal < len(m.imports) { alone &&= m.imports[goal].from == "odin_env" } else { alone = never_returns_to(m, goal - len(m.imports), known) && alone }
		}
	}
	known[function] = 2 if alone else 3
	return alone
}

@(private = "file")
join :: proc(to, from: []Origin) -> (grew: bool) {
	for o, i in from { if to[i] | o != to[i] { to[i] |= o; grew = true } }
	return
}

@(private = "file")
jump_to :: proc(w: ^Walk, depth: int) {
	goal := &w.scopes[len(w.scopes) - 1 - depth]
	if goal.op == .Loop { if join(w.loops[goal.loop], w.locals) { w.grew = true }; return }
	goal.reached = true
	join(goal.after, w.locals)
	if goal.gives { goal.result |= w.stack[len(w.stack) - 1] }
}

// Goes through the function once, with what is known so far of its loops.
@(private = "file")
follow :: proc(w: ^Walk) {
	take :: proc(w: ^Walk) -> Origin { return pop(&w.stack) }
	put :: proc(w: ^Walk, o: Origin) { append(&w.stack, o) }
	leaves :: proc(w: ^Walk, o: Origin) { if o & FRAME != 0 { w.refused = true } }
	either :: proc(all: ..Origin) -> Origin { // of a calculation that is not followed
		out := PLAIN
		for o in all { if o == 0 { return 0 }; if o & FRAME != 0 { out = PLAIN | FRAME } }
		return out
	}
	reach :: proc(w: ^Walk, i: int, address: Origin, size: int) -> bool {
		if address == PLAIN | FRAME { w.refused = true }
		w.within[i] = address == FRAME
		if w.within[i] && size > 0 && int(1) << uint(w.code[i].b) < size { w.refused = true }
		return w.within[i]
	}
	type := w.m.types[w.f.type]
	many := len(type.takes) + len(w.f.locals)
	w.locals = make([]Origin, many)
	for &o in w.locals { o = PLAIN }
	clear(&w.stack)
	clear(&w.scopes)
	w.doubles, w.wholes, w.not_numbers = false, false, false
	append(&w.scopes, Scope{op = .Block, gives = len(type.gives) == 1, after = make([]Origin, many)})
	loops, dead, dead_depth := 0, false, 0
	for it, i in w.code {
		if dead {
			#partial switch it.op {
			case .Loop: dead_depth += 1; loops += 1; if loops > len(w.loops) { append(&w.loops, make([]Origin, many)) }; continue
			case .Block, .If: dead_depth += 1; continue
			case .Else: if dead_depth > 0 { continue }
			case .End: if dead_depth > 0 { dead_depth -= 1; continue }
			case: continue
			}
		}
		if i == w.base { put(w, FRAME); continue }
		#partial switch it.op {
		case .Block, .Loop, .If:
			if it.op == .If { take(w) }
			s := Scope{op = it.op, gives = it.a != -64, height = len(w.stack), after = make([]Origin, many)}
			if it.op == .If { s.entry = make([]Origin, many); copy(s.entry, w.locals) }
			if it.op == .Loop {
				s.loop = loops
				loops += 1
				if loops > len(w.loops) { append(&w.loops, make([]Origin, many)) }
				join(w.loops[s.loop], w.locals)
				copy(w.locals, w.loops[s.loop])
			}
			append(&w.scopes, s)
		case .Else, .End:
			s := &w.scopes[len(w.scopes) - 1]
			if !dead && s.op != .Loop {
				s.reached = true
				join(s.after, w.locals)
				if s.gives { s.result |= take(w) }
			}
			if it.op == .Else {
				resize(&w.stack, s.height)
				copy(w.locals, s.entry)
				s.op = .Else
				dead = false
				continue
			}
			if s.op == .If { s.reached = true; join(s.after, s.entry) }
			if s.op != .Loop {
				resize(&w.stack, s.height)
				copy(w.locals, s.after)
				dead = !s.reached
				if !dead && s.gives { put(w, s.result) }
				if len(w.scopes) == 1 { leaves(w, s.result) }
			}
			pop(&w.scopes)
		case .Br: jump_to(w, int(it.a)); dead = true
		case .Br_If: take(w); jump_to(w, int(it.a))
		case .Br_Table: take(w); for l in it.labels { jump_to(w, l) }; dead = true
		case .Return: jump_to(w, len(w.scopes) - 1); dead = true
		case .Unreachable: dead = true
		case .Nop:
		case .Call, .Call_Indirect:
			goal := int(it.a)
			if it.op == .Call_Indirect { leaves(w, take(w)) } else { goal = w.m.imports[goal].type if goal < len(w.m.imports) else w.m.functions[goal - len(w.m.imports)].type }
			for _ in w.m.types[goal].takes { leaves(w, take(w)) }
			if len(w.m.types[goal].gives) == 1 { put(w, PLAIN) }
		case .Drop: take(w)
		case .Select: take(w); b := take(w); put(w, take(w) | b)
		case .Local_Get: put(w, w.locals[it.a])
		case .Local_Set: w.locals[it.a] = take(w)
		case .Local_Tee: w.locals[it.a] = w.stack[len(w.stack) - 1]
		case .Global_Get: put(w, PLAIN)
		case .Global_Set: leaves(w, take(w))
		case .Memory_Size, .I32_Const, .I64_Const, .F32_Const, .F64_Const: put(w, PLAIN)
		case .Memory_Grow: put(w, either(take(w)))
		case .Memory_Copy: // into the frame it is how a value that is known beforehand gets there
			leaves(w, take(w)); leaves(w, take(w))
			if reach(w, i, take(w), 0) && (w.code[i - 1].op != .I32_Const || w.code[i - 1].a & 7 != 0 || w.code[i - 2].op != .I32_Const || w.code[i - 2].a & 7 != 0) { w.refused = true }
		case .Memory_Fill:
			leaves(w, take(w)); leaves(w, take(w))
			if reach(w, i, take(w), 0) && (w.code[i - 1].op != .I32_Const || w.code[i - 1].a & 7 != 0 || w.code[i - 2].op != .I32_Const || w.code[i - 2].a != 0) { w.refused = true }
		case .I32_Add:
			b, a := take(w), take(w)
			put(w, FRAME if a | b == PLAIN | FRAME && (a == FRAME || b == FRAME) && a != b && (a == PLAIN || b == PLAIN) else either(a, b))
		case .I32_Sub:
			b, a := take(w), take(w)
			put(w, FRAME if a == FRAME && b == PLAIN else PLAIN if a == FRAME && b == FRAME else either(a, b))
		case .I32_Load ..= .I64_Load32_U:
			if reach(w, i, take(w), 4 if it.op == .I32_Load else 8) {
				#partial switch it.op {
				case .F64_Load: w.doubles = true
				case .I32_Load: w.wholes = true
				case .I64_Load: if w.code[i + 1].op != .I64_Store { w.wholes = true }
				case: w.refused = true
				}
			}
			put(w, PLAIN)
		case .I32_Store ..= .I64_Store32:
			leaves(w, take(w))
			if reach(w, i, take(w), 4 if it.op == .I32_Store else 8) {
				#partial switch it.op {
				case .F64_Store: w.doubles = true
				case .I32_Store: w.wholes = true
				case .I64_Store: // Odin writes constants and copies of any kind like this
					#partial switch w.code[i - 1].op {
					case .I64_Const: if math.is_nan(transmute(f64)w.code[i - 1].a) { w.not_numbers = true }
					case .I64_Load: if !w.within[i - 1] { w.wholes = true }
					case: w.wholes = true
					}
				case: w.refused = true
				}
			} else if it.op == .I64_Store && w.code[i - 1].op == .I64_Load && w.within[i - 1] { w.wholes = true }
		case .I32_Eqz, .I64_Eqz: take(w); put(w, PLAIN)
		case .I32_Eq ..= .I32_Ge_U, .I64_Eq ..= .F64_Ge: take(w); take(w); put(w, PLAIN)
		case .I32_Mul ..= .I32_Rotr, .I64_Add ..= .I64_Rotr, .F32_Add ..= .F32_Copysign, .F64_Add ..= .F64_Copysign: put(w, either(take(w), take(w)))
		case .I32_Clz ..= .I32_Popcnt, .I64_Clz ..= .I64_Popcnt, .F32_Abs ..= .F32_Sqrt, .F64_Abs ..= .F64_Sqrt, .I32_Wrap_I64 ..= .I64_Trunc_Sat_F64_U: put(w, either(take(w)))
		case: w.refused = true
		}
		if w.refused { return }
	}
}
