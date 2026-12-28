package translate

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"

// Clay's TypeScript has no labels, no whole numbers of 64 bits and no operators that work on 32-bit floats alone. So:
// - A jump out of several blocks stores the number of its goal in `b` and leaves one `while` after the other until it gets there.
// - An i64 is a pair of numbers of 32 bits; a function that gives one leaves the upper half in `state.high`.
// - Between two stores to memory, f32 arithmetic keeps the precision of f64. Results may therefore be more exact than Odin's own.
// - i32 values are always kept signed. An operator on bits, `| 0` too, takes a loop off the path on which Clay is fast, a comparison does not. So a
//   sum that goes into a variable is cut only when it left the 32 bits.

// A value on WebAssembly's stack, as an expression that has not been written yet. `reads`: the variables in it. `memory`: it also reads
// memory or globals. `test`: `low` is true or false. `sum`: the same
// before it is cut to 32 bits, and on which sides it may lie beyond them.
Value :: struct { low, high: string, wide, test, memory: bool, reads: []string, sum: string, above, below: bool }

Frame :: struct { op: Op, id, height, gives: int, wide, aimed, passed: bool }

// Luau allows 200 local variables in a function; what goes beyond lives in an array.
MOST_VARIABLES :: 150

Writer :: struct {
	m:         ^Module,
	f:         ^Function,
	out:       strings.Builder,
	stack:     [dynamic]Value,
	frames:    [dynamic]Frame,
	slots:     map[string]string, // names of variables beyond the parameters
	order:     [dynamic]string,
	spilled:   int,
	far:       bool, // `b` is needed
	depth:     int, // of indentation
	own:       Frame_Memory, // in a list, if it has a length
	at:        int, // the instruction
}

Shape :: struct { aimed, passed: bool }

line :: proc(w: ^Writer, args: ..any) {
	for _ in 0 ..< w.depth { strings.write_byte(&w.out, '\t') }
	fmt.sbprint(&w.out, ..args, sep = "")
	strings.write_byte(&w.out, '\n')
}

variable :: proc(w: ^Writer, name: string) -> string {
	if known, ok := w.slots[name]; ok { return known }
	own := strings.clone(name)
	w.slots[own] = own
	if len(w.order) < MOST_VARIABLES { append(&w.order, own) } else { w.slots[own] = fmt.aprintf("more[%d]", w.spilled); w.spilled += 1 }
	return w.slots[own]
}

slot :: proc(w: ^Writer, at: int, high := false) -> string { return variable(w, fmt.tprintf("s%d%s", at, "h" if high else "")) }

both :: proc(a, b: []string) -> []string {
	if len(a) == 0 { return b }
	if len(b) == 0 { return a }
	return slice.concatenate([][]string{a, b})
}

// The expression as a number.
number :: proc(v: Value) -> string { return fmt.aprintf("(%s ? 1 : 0)", v.low) if v.test else v.low }
condition :: proc(v: Value) -> string { return v.low if v.test else fmt.aprintf("%s !== 0", v.low) }

named :: proc(low: string, high := "") -> Value {
	reads := make([]string, 1 if high == "" else 2)
	reads[0] = low
	if high != "" { reads[1] = high }
	return {low = low, high = high, wide = high != "", reads = reads}
}

// The variable of a place of the stack.
slot_value :: proc(w: ^Writer, at: int, wide: bool) -> Value { return named(slot(w, at), slot(w, at, true) if wide else "") }

// Writes the value at a place of the stack into the variable of that place. What stands at a place reads variables of that place and of those
// above, never of those below; so whatever has been popped can still be written afterwards.
settle :: proc(w: ^Writer, at: int) {
	v := w.stack[at]
	own := slot_value(w, at, v.wide)
	if v.low == own.low && v.high == own.high && !v.test { return }
	w.stack[at] = {}
	keep(w, own.low)
	if v.wide { keep(w, own.high) }
	assign(w, own, v)
	w.stack[at] = own
}

assign :: proc(w: ^Writer, to, v: Value) {
	low, high := number(v), v.high
	if v.wide && strings.contains(high, to.low) && high != to.high { // each half may read the variable of the other
		if strings.contains(low, to.high) { spare := variable(w, "spare"); line(w, spare, " = ", low, ";"); low = spare }
		line(w, to.high, " = ", high, ";")
		if low != to.low { line(w, to.low, " = ", low, ";") }
		return
	}
	if v.sum != "" && !v.wide {
		line(w, to.low, " = ", v.sum, ";")
		above, below := fmt.tprintf("%s > 2147483647", to.low), fmt.tprintf("%s < -2147483648", to.low)
		line(w, "if (", fmt.tprintf("%s || %s", above, below) if v.above && v.below else above if v.above else below, ") { ", to.low, " = ", to.low, " | 0; }")
		return
	}
	if low != to.low { line(w, to.low, " = ", low, ";") }
	if v.wide && high != to.high { line(w, to.high, " = ", high, ";") }
}

// Before a variable changes: writes down what still has to read it.
keep :: proc(w: ^Writer, name: string) {
	for i in 0 ..< len(w.stack) { if slice.contains(w.stack[i].reads, name) { settle(w, i) } }
}
keep_memory :: proc(w: ^Writer) { for i in 0 ..< len(w.stack) { if w.stack[i].memory { settle(w, i) } } }
settle_sums :: proc(w: ^Writer, from: int) { for i in from ..< len(w.stack) { if w.stack[i].sum != "" && !w.stack[i].wide { settle(w, i) } } }
settle_all :: proc(w: ^Writer) { for i in 0 ..< len(w.stack) { settle(w, i) } }

push :: proc(w: ^Writer, v: Value) {
	append(&w.stack, v)
	if len(v.low) + len(v.high) > 160 || len(v.reads) > 12 { settle(w, len(w.stack) - 1) }
}
pop_any :: proc(w: ^Writer) -> Value { return pop(&w.stack) }

is_letter :: proc(c: rune) -> bool { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') }
is_name :: proc(s: string) -> bool {
	if s == "" { return false }
	for c in s { if !is_letter(c) && c != '_' && c != '[' && c != ']' { return false } }
	return true
}

// Pops a value that will be written more than once.
pop_name :: proc(w: ^Writer) -> Value {
	top := len(w.stack) - 1
	v := w.stack[top]
	if v.test || !is_name(v.low) || (v.wide && !is_name(v.high)) { settle(w, top) }
	return pop(&w.stack)
}

unary :: proc(w: ^Writer, format: string, test := false) {
	a := pop_any(w)
	push(w, {low = fmt.aprintf(format, number(a)), test = test, memory = a.memory, reads = a.reads})
}
binary :: proc(w: ^Writer, format: string, test := false) {
	b, a := pop_any(w), pop_any(w)
	push(w, {low = fmt.aprintf(format, number(a), number(b)), test = test, memory = a.memory || b.memory, reads = both(a.reads, b.reads)})
}

// Calls a helper of runtime.ts whose arguments are the uppermost `takes` values.
helper :: proc(w: ^Writer, name: string, takes: int, wide := false) {
	list := make([dynamic]string)
	from := len(w.stack) - takes
	for v in w.stack[from:] { append(&list, number(v)); if v.wide { append(&list, v.high) } }
	resize(&w.stack, from)
	call_into(w, fmt.aprintf("%s(%s)", name, strings.join(list[:], ", ")), true, wide)
}

call_into :: proc(w: ^Writer, call: string, gives, wide: bool) {
	if !gives { line(w, call, ";"); return }
	own := slot_value(w, len(w.stack), wide)
	keep(w, own.low)
	if wide { keep(w, own.high) }
	line(w, own.low, " = ", call, ";")
	if wide { line(w, own.high, " = state.high;") }
	append(&w.stack, own)
}

// The place in a view of memory whose elements hold `size` bytes. WebAssembly only expects the address to be a
// multiple of that. Where it is not, the view stops the program instead of giving a wrong number; -unaligned is for such programs.
place :: proc(base: string, offset: i64, size: int) -> string {
	if size == 1 { return base if offset == 0 else fmt.aprintf("%s + %d", base, offset) }
	return fmt.aprintf("%s / %d", base, size) if offset == 0 else fmt.aprintf("(%s + %d) / %d", base, offset, size)
}

// Memory ends far below 2 GB, so a sum that is an address needs no cut to 32 bits. One that is none is refused by the view.
address :: proc(a: Value) -> string { return a.sum if a.sum != "" else number(a) }

// The list of the function's own, where the instruction reaches that.
OWN :: "mOwn"
view_of :: proc(w: ^Writer, view: string) -> string { return OWN if w.own.length > 0 && w.own.within[w.at] else view }

load :: proc(w: ^Writer, it: Instruction, view: string, size: int) {
	if 1 << uint(it.b) < size { // one that may lie across the elements of the view
		a := pop_name(w)
		at := number(a) if it.a == 0 else fmt.aprintf("(%s + %d)", number(a), it.a)
		push(w, {low = fmt.aprintf("((%s & %d) === 0 ? %s[%s] : load_%s(%s))", at, size - 1, view, place(number(a), it.a, size), view, at), memory = true, reads = a.reads})
		return
	}
	a := pop_any(w)
	push(w, {low = fmt.aprintf("%s[%s]", view_of(w, view), place(address(a), it.a, size)), memory = true, reads = a.reads})
}

store :: proc(w: ^Writer, it: Instruction, view: string, size: int) {
	v := pop_any(w)
	if 1 << uint(it.b) < size {
		a := pop_name(w)
		keep_memory(w)
		at := number(a) if it.a == 0 else fmt.aprintf("(%s + %d)", number(a), it.a)
		line(w, "if ((", at, " & ", size - 1, ") === 0) { ", view, "[", place(number(a), it.a, size), "] = ", number(v), "; } else { store_", view, "(", at, ", ", number(v), "); }")
		return
	}
	a := pop_any(w)
	keep_memory(w)
	line(w, view_of(w, view), "[", place(address(a), it.a, size), "] = ", number(v), ";")
}

literal :: proc(v: f64) -> string {
	switch {
	case math.is_nan(v): return "NaN"
	case v == math.INF_F64: return "Infinity"
	case v == math.NEG_INF_F64: return "(-Infinity)"
	case v == 0: return "(-0)" if math.sign_bit(v) else "0"
	}
	return fmt.aprintf("(%.17g)" if v < 0 else "%.17g", v)
}

aim :: proc(w: ^Writer, depth: int) -> ^Frame { return &w.frames[len(w.frames) - 1 - depth] }

// What a jump carries has to be written before the test on which it depends.
ready :: proc(w: ^Writer, depth: int) { if goal := aim(w, depth); goal.gives == 1 && goal.op != .Loop { settle(w, len(w.stack) - 1) } }

leave :: proc(w: ^Writer, depth: int) {
	goal := aim(w, depth)
	if len(w.frames) - 1 == depth { // out of the function
		if goal.gives == 0 { line(w, "return;"); return }
		settle_sums(w, len(w.stack) - 1)
		v := w.stack[len(w.stack) - 1]
		if goal.wide { line(w, "state.high = ", v.high, ";") }
		line(w, "return ", number(v), ";")
		return
	}
	if goal.op != .Loop && goal.gives == 1 { assign(w, slot_value(w, goal.height, goal.wide), w.stack[len(w.stack) - 1]) }
	near := true
	for i in 0 ..< depth { if aim(w, i).aimed { near = false } }
	if near { line(w, "continue;" if goal.op == .Loop else "break;"); return }
	w.far = true
	line(w, "b = ", goal.id, "; break;")
}

// Which blocks are jumped to, and which are jumped across, by the order in which they open.
shapes :: proc(code: []Instruction) -> []Shape {
	list := make([dynamic]Shape)
	for round in 0 ..< 2 {
		open := make([dynamic]int, context.temp_allocator)
		count := 0
		jump :: proc(list: []Shape, open: []int, depth, round: int) {
			at := len(open) - 1 - depth
			if at < 0 { return }
			if round == 0 { list[open[at]].aimed = true; return }
			for i in at + 1 ..< len(open) { if list[open[i]].aimed { list[open[i]].passed = true } }
		}
		for it in code {
			#partial switch it.op {
			case .Block, .Loop, .If:
				append(&open, count)
				count += 1
				if round == 0 { append(&list, Shape{}) }
			case .End: if len(open) > 0 { pop(&open) }
			case .Br, .Br_If: jump(list[:], open[:], int(it.a), round)
			case .Br_Table: for l in it.labels { jump(list[:], open[:], l, round) }
			}
		}
	}
	return list[:]
}

// `alone`: a call never leads back to the function, so that all calls can share one list.
write_function :: proc(m: ^Module, f: ^Function, name: string, alone: bool) -> string {
	w := Writer{m = m, f = f, depth = 1}
	code := f.code
	if own, ok := frame_memory(m, f, alone); ok { w.own = own; code = own.code }
	type := m.types[f.type]
	kinds := slice.concatenate([][]Kind{type.takes, f.locals})
	local := make([]Value, len(kinds)) // as expressions that read themselves
	parameters := make([dynamic]string)
	for k, i in kinds {
		low := fmt.aprintf("l%d", i)
		if i < len(type.takes) { append(&parameters, low) } else { low = variable(&w, low) }
		high: string
		if k == .I64 {
			high = fmt.aprintf("l%dh", i)
			if i < len(type.takes) { append(&parameters, high) } else { high = variable(&w, high) }
		}
		local[i] = named(low, high)
	}
	shape := shapes(code)
	opened, dead, dead_depth := 0, false, 0
	gives_wide := len(type.gives) == 1 && type.gives[0] == .I64
	append(&w.frames, Frame{op = .Block, gives = len(type.gives), wide = gives_wide})
	for it, at in code {
		w.at = at
		if dead { // nothing here can be reached
			#partial switch it.op {
			case .Block, .Loop, .If: dead_depth += 1; opened += 1; continue
			case .Else: if dead_depth > 0 { continue }
			case .End: if dead_depth > 0 { dead_depth -= 1; continue }
			case: continue
			}
		}
		#partial switch it.op {
		case .Block, .Loop, .If:
			test: string
			if it.op == .If { test = condition(pop_any(&w)) }
			frame := Frame{op = it.op, id = opened + 1, aimed = shape[opened].aimed, passed = shape[opened].passed}
			opened += 1
			switch {
			case it.a == -64:
			case it.a < 0: frame.gives = 1; frame.wide = Kind(it.a & 0x7f) == .I64
			case: fail("A block takes several values")
			}
			settle_all(&w)
			frame.height = len(w.stack)
			if frame.aimed { line(&w, "while (true) {"); w.depth += 1 }
			if it.op == .If { line(&w, "if (", test, ") {"); w.depth += 1 }
			append(&w.frames, frame)
		case .Else, .End:
			frame := w.frames[len(w.frames) - 1]
			if len(w.frames) == 1 {
				if !dead { leave(&w, 0) } else if frame.gives == 1 { line(&w, "return 0;") }
				dead = false
				continue
			}
			if !dead && frame.gives == 1 { settle(&w, len(w.stack) - 1) }
			resize(&w.stack, frame.height)
			if it.op == .Else {
				w.depth -= 1
				line(&w, "} else {")
				w.depth += 1
				// Once one side goes on, so does the code after both.
				if !dead { w.frames[len(w.frames) - 1].op = .Else } else { w.frames[len(w.frames) - 1].op = .Drop }
				dead = false
				continue
			}
			pop(&w.frames)
			if frame.op == .If || frame.op == .Else || frame.op == .Drop { w.depth -= 1; line(&w, "}") }
			goes_on := !dead || frame.op == .If || frame.op == .Else
			if frame.aimed {
				if goes_on { line(&w, "break;") }
				w.depth -= 1
				line(&w, "}")
				if frame.op != .Loop { goes_on = true }
			}
			dead = false
			if frame.passed { // the next `while` outside passes the jump on, or is its goal
				for i := len(w.frames) - 1; i > 0; i -= 1 {
					outer := w.frames[i]
					if !outer.aimed { continue }
					line(&w, "if (b !== 0) { if (b === ", outer.id, ") { b = 0; continue; } break; }" if outer.op == .Loop else ") { b = 0; } break; }")
					break
				}
			}
			if frame.gives == 1 {
				append(&w.stack, slot_value(&w, frame.height, frame.wide))
			}
			if !goes_on { dead = true }
		case .Br: ready(&w, int(it.a)); leave(&w, int(it.a)); dead = true
		case .Return: leave(&w, len(w.frames) - 1); dead = true
		case .Br_If:
			test := condition(pop_any(&w))
			ready(&w, int(it.a))
			line(&w, "if (", test, ") {")
			w.depth += 1
			leave(&w, int(it.a))
			w.depth -= 1
			line(&w, "}")
		case .Br_Table:
			index := pop_name(&w)
			last := it.labels[len(it.labels) - 1]
			ready(&w, last)
			for i := 0; i < len(it.labels) - 1; {
				n := i
				for n < len(it.labels) - 1 && it.labels[n] == it.labels[i] { n += 1 }
				if it.labels[i] != last {
					if n == i + 1 { line(&w, "if (", index.low, " === ", i, ") {") } else { line(&w, "if (", index.low, " >= ", i, " && ", index.low, " < ", n, ") {") }
					w.depth += 1
					leave(&w, it.labels[i])
					w.depth -= 1
					line(&w, "}")
				}
				i = n
			}
			leave(&w, last)
			dead = true
		case .Unreachable: line(&w, "trap();"); dead = true
		case .Nop:
		case .Call, .Call_Indirect:
			goal := int(it.a)
			callee: Signature
			called: string
			index: Value
			if it.op == .Call {
				callee = m.types[m.imports[goal].type if goal < len(m.imports) else m.functions[goal - len(m.imports)].type]
				called = function_name(m, goal)
			} else {
				callee = m.types[goal]
				index = pop_any(&w)
			}
			list := make([dynamic]string)
			if it.op == .Call_Indirect { called = fmt.aprintf("call_%s", signature_name(callee)); append(&list, number(index)) }
			from := len(w.stack) - len(callee.takes)
			settle_sums(&w, from)
			for v in w.stack[from:] { append(&list, number(v)); if v.wide { append(&list, v.high) } }
			resize(&w.stack, from)
			keep_memory(&w)
			call_into(&w, fmt.aprintf("%s(%s)", called, strings.join(list[:], ", ")), len(callee.gives) == 1, len(callee.gives) == 1 && callee.gives[0] == .I64)
		case .Drop: pop_any(&w)
		case .Select:
			c := pop_any(&w)
			b, a := pop_any(&w), pop_any(&w)
			reads := both(both(a.reads, b.reads), c.reads)
			v := Value{memory = a.memory || b.memory || c.memory, reads = reads, wide = a.wide}
			v.low = fmt.aprintf("(%s ? %s : %s)", condition(c), number(a), number(b))
			if a.wide { v.high = fmt.aprintf("(%s ? %s : %s)", condition(c), a.high, b.high) }
			push(&w, v)
		case .Local_Get: push(&w, local[it.a])
		case .Local_Set, .Local_Tee:
			to := local[it.a]
			if to.wide { settle(&w, len(w.stack) - 1) } // its halves may read the local itself
			v := pop_any(&w)
			keep(&w, to.low)
			if to.wide { keep(&w, to.high) }
			assign(&w, to, v)
			if it.op == .Local_Tee { push(&w, to) }
		case .Global_Get: push(&w, {low = fmt.aprintf("state.g%d", it.a), memory = true})
		case .Global_Set:
			v := pop_any(&w)
			keep_memory(&w)
			line(&w, "state.g", it.a, " = ", number(v), ";")
		case .I32_Const: push(&w, {low = fmt.aprintf("(%d)" if it.a < 0 else "%d", it.a)})
		case .I64_Const:
			low, high := i32(it.a), i32(it.a >> 32)
			push(&w, {low = fmt.aprintf("(%d)" if low < 0 else "%d", low), high = fmt.aprintf("(%d)" if high < 0 else "%d", high), wide = true})
		case .F32_Const, .F64_Const: push(&w, {low = literal(it.float)})
		case .Memory_Size: push(&w, {low = "state.pages", memory = true})
		case .Memory_Grow: helper(&w, "memory_grow", 1)
		case .Memory_Copy, .Memory_Fill:
			n, v, to := pop_any(&w), pop_any(&w), pop_any(&w)
			keep_memory(&w)
			if w.own.length > 0 && w.own.within[at] {
				size := 8 if w.own.doubles else 4
				from, end := place(address(to), 0, size), place(address(to), code[at - 1].a, size)
				if it.op == .Memory_Fill { line(&w, OWN, ".fill(0, ", from, ", ", end, ");"); continue }
				line(&w, "for (let i = 0; i < ", int(code[at - 1].a) / size, "; i += 1) { ", OWN, "[", from, " + i] = ", "F64" if w.own.doubles else "I32", "[", int(code[at - 2].a) / size, " + i]; }")
				continue
			}
			line(&w, "memory_copy(" if it.op == .Memory_Copy else "memory_fill(", number(to), ", ", number(v), ", ", number(n), ");")
		case: write_operation(&w, it)
		}
	}
	b: strings.Builder
	if w.own.length > 0 { fmt.sbprintf(&b, "const own_%s = new Array<number>(%d).fill(0);\n", name, w.own.length) }
	fmt.sbprintf(&b, "// %s\nexport function %s(", f.name, name)
	for p, i in parameters { fmt.sbprintf(&b, "%s%s: number", ", " if i > 0 else "", p) }
	fmt.sbprintf(&b, "): %s {{\n", "number" if len(type.gives) == 1 else "void")
	if w.far { append(&w.order, "b") }
	for v in w.order { fmt.sbprintf(&b, "\tlet %s = 0;\n", v) }
	if w.spilled > 0 { fmt.sbprintf(&b, "\tconst more = new Array<number>(%d).fill(0);\n", w.spilled) }
	// A view that belongs to the function itself is reached in one step.
	if w.own.length > 0 { fmt.sbprintf(&b, "\tconst %s = own_%s;\n", OWN, name) }
	body := strings.to_string(w.out)
	for view in ([]string{"U8", "I8", "U16", "I16", "I32", "F32", "F64"}) {
		used := fmt.tprintf("%s[", view)
		if !strings.contains(body, used) { continue }
		fmt.sbprintf(&b, "\tconst m%s = %s;\n", view, view)
		body, _ = strings.replace_all(body, used, fmt.tprintf("m%s[", view))
	}
	strings.write_string(&b, body)
	strings.write_string(&b, "}\n")
	return strings.to_string(b)
}
