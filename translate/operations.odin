package translate

import "core:fmt"
import "core:strconv"
import "core:strings"

// What works on values and memory alone.
write_operation :: proc(w: ^Writer, it: Instruction) {
	#partial switch it.op {
	case .I32_Load: load(w, it, "I32", 4)
	case .F32_Load: load(w, it, "F32", 4)
	case .F64_Load: load(w, it, "F64", 8)
	case .I32_Load8_S: load(w, it, "I8", 1)
	case .I32_Load8_U: load(w, it, "U8", 1)
	case .I32_Load16_S: load(w, it, "I16", 2)
	case .I32_Load16_U: load(w, it, "U16", 2)
	case .I64_Load8_S: load(w, it, "I8", 1); extend(w, true)
	case .I64_Load8_U: load(w, it, "U8", 1); extend(w, false)
	case .I64_Load16_S: load(w, it, "I16", 2); extend(w, true)
	case .I64_Load16_U: load(w, it, "U16", 2); extend(w, false)
	case .I64_Load32_S: load(w, it, "I32", 4); extend(w, true)
	case .I64_Load32_U: load(w, it, "I32", 4); extend(w, false)
	case .I64_Load:
		if w.own.length > 0 && w.own.within[w.at] && w.own.doubles { load(w, it, "F64", 8); return }
		a := pop_name(w)
		upper := it
		upper.a += 4
		append(&w.stack, a)
		load(w, it, "I32", 4)
		v := pop_any(w)
		append(&w.stack, a)
		load(w, upper, "I32", 4)
		v.high, v.wide = pop_any(w).low, true
		push(w, v)
	case .I32_Store: store(w, it, "I32", 4)
	case .F32_Store: store(w, it, "F32", 4)
	case .F64_Store: store(w, it, "F64", 8)
	case .I32_Store8, .I64_Store8: narrow(w); store(w, it, "U8", 1)
	case .I32_Store16, .I64_Store16: narrow(w); store(w, it, "U16", 2)
	case .I64_Store32: narrow(w); store(w, it, "I32", 4)
	case .I64_Store:
		if w.own.length > 0 && w.own.within[w.at] && w.own.doubles {
			if from := w.own.code[w.at - 1]; from.op == .I64_Const { pop_any(w); push(w, {low = literal(transmute(f64)from.a)}) } // else a copy
			store(w, it, "F64", 8)
			return
		}
		// Its first half must not change what the second is read from.
		if w.stack[len(w.stack) - 1].memory { settle(w, len(w.stack) - 1) }
		v := pop_any(w)
		a := pop_name(w)
		upper := it
		upper.a += 4
		append(&w.stack, a, Value{low = v.low, reads = v.reads})
		store(w, it, "I32", 4)
		append(&w.stack, a, Value{low = v.high, reads = v.reads})
		store(w, upper, "I32", 4)

	case .I32_Eqz:
		if a := w.stack[len(w.stack) - 1]; a.test { a = pop_any(w); push(w, {low = fmt.aprintf("!(%s)", a.low), test = true, memory = a.memory, reads = a.reads}) } else { unary(w, "%s === 0", true) }
	case .I32_Eq: binary(w, "%s === %s", true)
	case .I32_Ne: binary(w, "%s !== %s", true)
	case .I32_Lt_S, .F32_Lt, .F64_Lt: binary(w, "%s < %s", true)
	case .I32_Gt_S, .F32_Gt, .F64_Gt: binary(w, "%s > %s", true)
	case .I32_Le_S, .F32_Le, .F64_Le: binary(w, "%s <= %s", true)
	case .I32_Ge_S, .F32_Ge, .F64_Ge: binary(w, "%s >= %s", true)
	case .I32_Lt_U: compare_unsigned(w, "<")
	case .I32_Gt_U: compare_unsigned(w, ">")
	case .I32_Le_U: compare_unsigned(w, "<=")
	case .I32_Ge_U: compare_unsigned(w, ">=")
	case .F32_Eq, .F64_Eq: binary(w, "%s === %s", true)
	case .F32_Ne, .F64_Ne: binary(w, "%s !== %s", true)
	case .I32_Clz: unary(w, "Math.clz32(%s)")
	case .I32_Ctz: unary(w, "ctz(%s)")
	case .I32_Popcnt: unary(w, "popcount(%s)")
	case .I32_Add: sum(w, "+")
	case .I32_Sub: sum(w, "-")
	case .I32_Mul: binary(w, "Math.imul(%s, %s)")
	case .I32_Div_S: divide(w, "(%s / %s | 0)", "divide(%s, %s)")
	case .I32_Div_U: divide(w, "Math.floor((%s >>> 0) / %s)", "divide_unsigned(%s, %s)")
	case .I32_Rem_S: divide(w, "(%s %% %s | 0)", "rest(%s, %s)")
	case .I32_Rem_U: divide(w, "((%s >>> 0) %% %s)", "rest_unsigned(%s, %s)")
	case .I32_And: binary(w, "(%s & %s)")
	case .I32_Or: binary(w, "(%s | %s)")
	case .I32_Xor: binary(w, "(%s ^ %s)")
	case .I32_Shl: binary(w, "(%s << %s)")
	case .I32_Shr_S: binary(w, "(%s >> %s)")
	case .I32_Shr_U: binary(w, "(%s >>> %s | 0)")
	case .I32_Rotl: binary(w, "turn_left(%s, %s)")
	case .I32_Rotr: binary(w, "turn_right(%s, %s)")

	case .I64_And: halves(w, "&")
	case .I64_Or: halves(w, "|")
	case .I64_Xor: halves(w, "^")
	case .I64_Add: helper(w, "wide_add", 2, true)
	case .I64_Sub: helper(w, "wide_subtract", 2, true)
	case .I64_Mul: multiply(w)
	case .I64_Div_S: helper(w, "wide_divide", 2, true)
	case .I64_Div_U: helper(w, "wide_divide_unsigned", 2, true)
	case .I64_Rem_S: helper(w, "wide_rest", 2, true)
	case .I64_Rem_U: helper(w, "wide_rest_unsigned", 2, true)
	case .I64_Shl: if !shift(w, it.op) { helper(w, "wide_shift_left", 2, true) }
	case .I64_Shr_S: if !shift(w, it.op) { helper(w, "wide_shift_right", 2, true) }
	case .I64_Shr_U: if !shift(w, it.op) { helper(w, "wide_shift_right_unsigned", 2, true) }
	case .I64_Rotl: if !shift(w, it.op) { helper(w, "wide_turn_left", 2, true) }
	case .I64_Rotr: if !shift(w, it.op) { helper(w, "wide_turn_right", 2, true) }
	case .I64_Clz: helper(w, "wide_clz", 1, true)
	case .I64_Ctz: helper(w, "wide_ctz", 1, true)
	case .I64_Popcnt: helper(w, "wide_popcount", 1, true)
	case .I64_Eqz: compare(w, 1, "(%s | %s) === 0")
	case .I64_Eq: compare(w, 2, "%[0]s === %[2]s && %[1]s === %[3]s")
	case .I64_Ne: compare(w, 2, "(%[0]s !== %[2]s || %[1]s !== %[3]s)")
	case .I64_Lt_S: compare(w, 2, "wide_less(%s, %s, %s, %s)")
	case .I64_Ge_S: compare(w, 2, "!wide_less(%s, %s, %s, %s)")
	case .I64_Gt_S: compare(w, 2, "wide_less(%[2]s, %[3]s, %[0]s, %[1]s)")
	case .I64_Le_S: compare(w, 2, "!wide_less(%[2]s, %[3]s, %[0]s, %[1]s)")
	case .I64_Lt_U: compare(w, 2, "wide_less_unsigned(%s, %s, %s, %s)")
	case .I64_Ge_U: compare(w, 2, "!wide_less_unsigned(%s, %s, %s, %s)")
	case .I64_Gt_U: compare(w, 2, "wide_less_unsigned(%[2]s, %[3]s, %[0]s, %[1]s)")
	case .I64_Le_U: compare(w, 2, "!wide_less_unsigned(%[2]s, %[3]s, %[0]s, %[1]s)")

	case .F32_Abs, .F64_Abs: unary(w, "Math.abs(%s)")
	case .F32_Neg, .F64_Neg: unary(w, "(-%s)")
	case .F32_Ceil, .F64_Ceil: unary(w, "Math.ceil(%s)")
	case .F32_Floor, .F64_Floor: unary(w, "Math.floor(%s)")
	case .F32_Trunc, .F64_Trunc: unary(w, "Math.trunc(%s)")
	case .F32_Nearest, .F64_Nearest: unary(w, "nearest(%s)")
	case .F32_Sqrt, .F64_Sqrt: unary(w, "Math.sqrt(%s)")
	case .F32_Add, .F64_Add: binary(w, "(%s + %s)")
	case .F32_Sub, .F64_Sub: binary(w, "(%s - %s)")
	case .F32_Mul, .F64_Mul: binary(w, "(%s * %s)")
	case .F32_Div, .F64_Div: binary(w, "(%s / %s)")
	case .F32_Min, .F64_Min: binary(w, "Math.min(%s, %s)")
	case .F32_Max, .F64_Max: binary(w, "Math.max(%s, %s)")
	case .F32_Copysign, .F64_Copysign: binary(w, "copy_sign(%s, %s)")

	case .I32_Wrap_I64: narrow(w)
	case .I64_Extend_I32_S: extend(w, true)
	case .I64_Extend_I32_U: extend(w, false)
	case .I32_Trunc_F32_S, .I32_Trunc_F64_S, .I32_Trunc_Sat_F32_S, .I32_Trunc_Sat_F64_S: unary(w, "whole(%s)")
	case .I32_Trunc_F32_U, .I32_Trunc_F64_U, .I32_Trunc_Sat_F32_U, .I32_Trunc_Sat_F64_U: unary(w, "whole_unsigned(%s)")
	case .I64_Trunc_F32_S, .I64_Trunc_F64_S, .I64_Trunc_Sat_F32_S, .I64_Trunc_Sat_F64_S: helper(w, "wide_whole", 1, true)
	case .I64_Trunc_F32_U, .I64_Trunc_F64_U, .I64_Trunc_Sat_F32_U, .I64_Trunc_Sat_F64_U: helper(w, "wide_whole_unsigned", 1, true)
	case .F32_Convert_I32_S: single(w, "-16777216", "%s")
	case .F64_Convert_I32_S, .F64_Promote_F32: unary(w, "%s")
	case .F32_Convert_I32_U: single(w, "0", "%s >>> 0")
	case .F64_Convert_I32_U: unary(w, "(%s >>> 0)")
	case .F32_Convert_I64_S, .F64_Convert_I64_S: helper(w, "wide_number", 1)
	case .F32_Convert_I64_U, .F64_Convert_I64_U: helper(w, "wide_number_unsigned", 1)
	case .F32_Demote_F64: unary(w, "Math.fround(%s)")
	case .I32_Reinterpret_F32: unary(w, "bits_of(%s)")
	case .F32_Reinterpret_I32: unary(w, "float_of(%s)")
	case .I64_Reinterpret_F64: helper(w, "wide_bits_of", 1, true)
	case .F64_Reinterpret_I64: helper(w, "double_of", 1)
	case .I32_Extend8_S: unary(w, "(%s << 24 >> 24)")
	case .I32_Extend16_S: unary(w, "(%s << 16 >> 16)")
	case .I64_Extend8_S: narrow(w); unary(w, "(%s << 24 >> 24)"); extend(w, true)
	case .I64_Extend16_S: narrow(w); unary(w, "(%s << 16 >> 16)"); extend(w, true)
	case .I64_Extend32_S: narrow(w); extend(w, true)
	case: fail("This instruction is not translated yet:", it.op)
	}
}

@(private = "file")
sum :: proc(w: ^Writer, sign: string) {
	b, a := pop_any(w), pop_any(w)
	// f64 holds a sum of sums exactly, so one cut at the end does for all of them.
	n, known := constant(address(b))
	known &&= a.sum == ""
	adds := (n >= 0) == (sign == "+")
	push(w, {
		low = fmt.aprintf("(%s %s %s | 0)", address(a), sign, address(b)), sum = fmt.aprintf("(%s %s %s)", address(a), sign, address(b)),
		above = !known || adds, below = !known || !adds, memory = a.memory || b.memory, reads = both(a.reads, b.reads),
	})
}

// i32 to f32. `Math.fround` takes Clay as long as several accesses to memory, and an f32 holds every whole number up to 2^24 as it is.
@(private = "file")
single :: proc(w: ^Writer, least, whole: string) {
	v := pop_name(w)
	push(w, {low = fmt.aprintf("(%s >= %s && %s <= 16777216 ? %s : Math.fround(%s))", v.low, least, v.low, v.low, fmt.tprintf(whole, v.low)), memory = v.memory, reads = v.reads})
}

// i32 to i64.
@(private = "file")
extend :: proc(w: ^Writer, signed: bool) {
	if !signed { v := pop_any(w); push(w, {low = number(v), high = "0", wide = true, memory = v.memory, reads = v.reads}); return }
	v := pop_name(w)
	push(w, {low = v.low, high = fmt.aprintf("(%s >> 31)", v.low), wide = true, reads = v.reads})
}

// The lower half of an i64.
@(private = "file")
narrow :: proc(w: ^Writer) { narrow_at(w, len(w.stack) - 1) }
@(private = "file")
narrow_at :: proc(w: ^Writer, at: int) { v := &w.stack[at]; v.wide, v.high = false, "" }

@(private = "file")
halves :: proc(w: ^Writer, sign: string) {
	b, a := pop_any(w), pop_any(w)
	push(w, {low = half(sign, a.low, b.low), high = half(sign, a.high, b.high), wide = true, memory = a.memory || b.memory, reads = both(a.reads, b.reads)})
}

@(private = "file")
compare :: proc(w: ^Writer, takes: int, format: string) {
	b: Value
	if takes == 2 { b = pop_any(w) }
	a := pop_any(w)
	low := fmt.aprintf(format, a.low, a.high) if takes == 1 else fmt.aprintf(format, a.low, a.high, b.low, b.high)
	push(w, {low = low, test = true, memory = a.memory || b.memory, reads = both(a.reads, b.reads)})
}

// The number, if the expression is nothing else.
@(private = "file")
constant :: proc(text: string) -> (n: int, ok: bool) { return strconv.parse_int(strings.trim(text, "()"), 10) }

// One half of `a sign b`. A mask is often nothing or everything in one of its halves.
@(private = "file")
half :: proc(sign, a, b: string) -> string {
	other := a
	n, known := constant(b)
	if !known { n, known = constant(a); other = b }
	if known {
		switch {
		case n == 0: return "0" if sign == "&" else other
		case n == -1 && sign == "&": return other
		}
	}
	return fmt.aprintf("(%s %s %s)", a, sign, b)
}

@(private = "file")
compare_unsigned :: proc(w: ^Writer, sign: string) {
	unsigned :: proc(v: Value) -> string {
		if n, known := constant(number(v)); known && n >= 0 { return number(v) }
		return fmt.aprintf("(%s >>> 0)", number(v))
	}
	b := pop_any(w)
	if n, known := constant(number(b)); known && n >= 0 { // told without an operator on bits
		a := pop_name(w)
		within := sign[0] == '<'
		push(w, {low = fmt.aprintf("(%s %s 0 %s %s %s %d)", a.low, ">=" if within else "<", "&&" if within else "||", a.low, sign, n), test = true, memory = a.memory, reads = a.reads})
		return
	}
	a := pop_any(w)
	push(w, {low = fmt.aprintf("%s %s %s", unsigned(a), sign, unsigned(b)), test = true, memory = a.memory || b.memory, reads = both(a.reads, b.reads)})
}

// `simple` serves for a constant from 2 on: it is not 0, and the result needs no cut to 32 bits that `simple` does not make.
@(private = "file")
divide :: proc(w: ^Writer, simple, general: string) {
	n, known := constant(number(w.stack[len(w.stack) - 1]))
	binary(w, simple if known && n > 1 else general)
}

// Shifts and turns by a constant.
@(private = "file")
shift :: proc(w: ^Writer, op: Op) -> bool {
	by, known := constant(w.stack[len(w.stack) - 1].low)
	if !known { return false }
	pop_any(w)
	n := uint(by) & 63
	if op == .I64_Rotr { n = (64 - n) & 63 }
	if n == 0 { return true }
	a := pop_name(w)
	low, high := a.low, a.high
	left :: proc(a: string, n: uint) -> string { return a if n == 0 else fmt.aprintf("(%s << %d)", a, n) }
	// The 32 bits that stand in `high`:`low` from bit 32 - n on.
	across :: proc(high, low: string, n: uint) -> string { return high if n == 0 else fmt.aprintf("(%s << %d | %s >>> %d)", high, n, low, 32 - n) }
	#partial switch op {
	case .I64_Shl:
		if n >= 32 { low, high = "0", left(low, n - 32) } else { low, high = left(low, n), across(high, low, n) }
	case .I64_Shr_U:
		if n >= 32 { low, high = high if n == 32 else fmt.aprintf("(%s >>> %d | 0)", high, n - 32), "0" } else { low, high = across(high, low, 32 - n), fmt.aprintf("(%s >>> %d | 0)", high, n) }
	case .I64_Shr_S:
		if n >= 32 { low, high = high if n == 32 else fmt.aprintf("(%s >> %d)", high, n - 32), fmt.aprintf("(%s >> 31)", high) } else { low, high = across(high, low, 32 - n), fmt.aprintf("(%s >> %d)", high, n) }
	case .I64_Rotl, .I64_Rotr:
		if n >= 32 { low, high = high, low; n -= 32 }
		low, high = across(low, high, n), across(high, low, n)
	}
	push(w, {low = low, high = high, wide = true, reads = a.reads})
	return true
}

// Two numbers without an upper half are multiplied in place, as hashes do it all the time; see wide_multiply for how.
@(private = "file")
multiply :: proc(w: ^Writer) {
	top := len(w.stack) - 1
	if w.stack[top].high != "0" || w.stack[top - 1].high != "0" { helper(w, "wide_multiply", 2, true); return }
	names: [2]string
	for i in 0 ..< 2 {
		at := top - i
		narrow_at(w, at)
		if _, known := constant(w.stack[at].low); !known && !is_name(w.stack[at].low) { settle(w, at) }
		names[i] = w.stack[at].low
	}
	pop_any(w); pop_any(w)
	unsigned :: proc(a: string) -> string {
		if n, known := constant(a); known { return fmt.aprintf("%d", u32(n)) }
		return fmt.aprintf("(%s >>> 0)", a)
	}
	own := slot_value(w, len(w.stack), true)
	keep(w, own.low)
	keep(w, own.high)
	low := variable(w, "spare")
	line(w, low, " = Math.imul(", names[1], ", ", names[0], ");")
	line(w, own.high, " = Math.floor((", unsigned(names[1]), " * ", unsigned(names[0]), " - (", low, " >>> 0)) / 4294967296 + 0.5) | 0;")
	line(w, own.low, " = ", low, ";")
	append(&w.stack, own)
}
