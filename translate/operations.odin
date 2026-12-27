package translate

import "core:fmt"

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
	case .I32_Lt_U: binary(w, "(%s >>> 0) < (%s >>> 0)", true)
	case .I32_Gt_U: binary(w, "(%s >>> 0) > (%s >>> 0)", true)
	case .I32_Le_U: binary(w, "(%s >>> 0) <= (%s >>> 0)", true)
	case .I32_Ge_U: binary(w, "(%s >>> 0) >= (%s >>> 0)", true)
	case .F32_Eq, .F64_Eq: binary(w, "%s === %s", true)
	case .F32_Ne, .F64_Ne: binary(w, "%s !== %s", true)
	case .I32_Clz: unary(w, "Math.clz32(%s)")
	case .I32_Ctz: unary(w, "ctz(%s)")
	case .I32_Popcnt: unary(w, "popcount(%s)")
	case .I32_Add: sum(w, "+")
	case .I32_Sub: sum(w, "-")
	case .I32_Mul: binary(w, "Math.imul(%s, %s)")
	case .I32_Div_S: binary(w, "divide(%s, %s)")
	case .I32_Div_U: binary(w, "divide_unsigned(%s, %s)")
	case .I32_Rem_S: binary(w, "rest(%s, %s)")
	case .I32_Rem_U: binary(w, "rest_unsigned(%s, %s)")
	case .I32_And: binary(w, "(%s & %s)")
	case .I32_Or: binary(w, "(%s | %s)")
	case .I32_Xor: binary(w, "(%s ^ %s)")
	case .I32_Shl: binary(w, "(%s << %s)")
	case .I32_Shr_S: binary(w, "(%s >> %s)")
	case .I32_Shr_U: binary(w, "(%s >>> %s | 0)")
	case .I32_Rotl: binary(w, "turn_left(%s, %s)")
	case .I32_Rotr: binary(w, "turn_right(%s, %s)")

	case .I64_And: halves(w, "(%s & %s)")
	case .I64_Or: halves(w, "(%s | %s)")
	case .I64_Xor: halves(w, "(%s ^ %s)")
	case .I64_Add: helper(w, "wide_add", 2, true)
	case .I64_Sub: helper(w, "wide_subtract", 2, true)
	case .I64_Mul: helper(w, "wide_multiply", 2, true)
	case .I64_Div_S: helper(w, "wide_divide", 2, true)
	case .I64_Div_U: helper(w, "wide_divide_unsigned", 2, true)
	case .I64_Rem_S: helper(w, "wide_rest", 2, true)
	case .I64_Rem_U: helper(w, "wide_rest_unsigned", 2, true)
	case .I64_Shl: helper(w, "wide_shift_left", 2, true)
	case .I64_Shr_S: helper(w, "wide_shift_right", 2, true)
	case .I64_Shr_U: helper(w, "wide_shift_right_unsigned", 2, true)
	case .I64_Rotl: helper(w, "wide_turn_left", 2, true)
	case .I64_Rotr: helper(w, "wide_turn_right", 2, true)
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
	case .F32_Convert_I32_S: unary(w, "Math.fround(%s)")
	case .F64_Convert_I32_S, .F64_Promote_F32: unary(w, "%s")
	case .F32_Convert_I32_U: unary(w, "Math.fround(%s >>> 0)")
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
	b, a := w.stack[len(w.stack) - 1], w.stack[len(w.stack) - 2]
	text := fmt.aprintf("(%s %s %s)", number(a), sign, number(b))
	binary(w, fmt.aprintf("(%%s %s %%s | 0)", sign))
	if v := &w.stack[len(w.stack) - 1]; len(v.low) > 0 && v.low[0] == '(' { v.sum = text }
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
narrow :: proc(w: ^Writer) { v := &w.stack[len(w.stack) - 1]; v.wide, v.high = false, "" }

@(private = "file")
halves :: proc(w: ^Writer, format: string) {
	b, a := pop_any(w), pop_any(w)
	push(w, {low = fmt.aprintf(format, a.low, b.low), high = fmt.aprintf(format, a.high, b.high), wide = true, memory = a.memory || b.memory, reads = both(a.reads, b.reads)})
}

@(private = "file")
compare :: proc(w: ^Writer, takes: int, format: string) {
	b: Value
	if takes == 2 { b = pop_any(w) }
	a := pop_any(w)
	low := fmt.aprintf(format, a.low, a.high) if takes == 1 else fmt.aprintf(format, a.low, a.high, b.low, b.high)
	push(w, {low = low, test = true, memory = a.memory || b.memory, reads = both(a.reads, b.reads)})
}
