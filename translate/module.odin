package translate

import "core:fmt"
import "core:os"

// What a WebAssembly file holds, as far as Odin writes it. The numbers are those of the file format.
Kind :: enum u8 { I32 = 0x7f, I64 = 0x7e, F32 = 0x7d, F64 = 0x7c }
Signature :: struct { takes, gives: []Kind }
Import :: struct { from, name: string, type: int }
Global :: struct { kind: Kind, start: i64 }
Export :: struct { name: string, function: int }
Segment :: struct { offset: int, bytes: []u8 }
Function :: struct { type: int, name: string, locals: []Kind, code: []Instruction }
Module :: struct {
	types:     []Signature,
	imports:   []Import, // functions; they come first in the numbering
	functions: []Function,
	globals:   []Global,
	exports:   []Export,
	table:     []int, // function by place in the table, or -1
	data:      []Segment,
	pages:     int,
}

// `a`: the number, depth, or offset in memory. `b`: the alignment to expect, as a power of two. `labels`: of br_table, the default last.
Instruction :: struct { op: Op, a: i64, b: int, float: f64, labels: []int }

Reader :: struct { bytes: []u8, at: int }

fail :: proc(args: ..any) -> ! { fmt.eprintln(..args); os.exit(1) }

byte_of :: proc(r: ^Reader) -> u8 { r.at += 1; return r.bytes[r.at - 1] }
take :: proc(r: ^Reader, n: int) -> []u8 { r.at += n; return r.bytes[r.at - n:r.at] }
text :: proc(r: ^Reader) -> string { return string(take(r, unsigned(r))) }

unsigned :: proc(r: ^Reader) -> int {
	value: u64
	for shift: uint = 0; true; shift += 7 {
		b := byte_of(r)
		value |= u64(b & 0x7f) << shift
		if b < 0x80 { return int(value) }
	}
	unreachable()
}

signed :: proc(r: ^Reader) -> i64 {
	value: i64
	for shift: uint = 0; true; {
		b := byte_of(r)
		value |= i64(b & 0x7f) << shift
		shift += 7
		if b < 0x80 {
			if b & 0x40 != 0 && shift < 64 { value |= -1 << shift }
			return value
		}
	}
	unreachable()
}

@(private = "file")
kinds :: proc(r: ^Reader) -> []Kind {
	list := make([]Kind, unsigned(r))
	for &k in list { k = Kind(byte_of(r)) }
	return list
}

@(private = "file")
constant :: proc(r: ^Reader) -> i64 {
	it := instruction(r)
	if it.op != .I32_Const && it.op != .I64_Const { fail("A start value is not a plain whole number") }
	if instruction(r).op != .End { fail("A start value is an expression") }
	return it.a
}

read_module :: proc(bytes: []u8) -> (m: Module) {
	if len(bytes) < 8 || string(bytes[:4]) != "\x00asm" { fail("This is not a WebAssembly file") }
	file := Reader{bytes, 8}
	for file.at < len(bytes) {
		id := byte_of(&file)
		r := Reader{take(&file, unsigned(&file)), 0}
		if id == 0 { if text(&r) == "name" { read_names(&r, &m) }; continue }
		count := unsigned(&r) if id != 8 else 0
		switch id {
		case 1:
			m.types = make([]Signature, count)
			for &t in m.types {
				if byte_of(&r) != 0x60 { fail("Unknown kind of type") }
				t.takes = kinds(&r)
				t.gives = kinds(&r)
				if len(t.gives) > 1 { fail("A function gives several values") }
			}
		case 2:
			m.imports = make([]Import, count)
			for &i in m.imports {
				i.from, i.name = text(&r), text(&r)
				if byte_of(&r) != 0 { fail("Only functions can be imported, not", i.from, i.name) }
				i.type = unsigned(&r)
			}
		case 3:
			m.functions = make([]Function, count)
			for &f in m.functions { f.type = unsigned(&r) }
		case 4:
			if count != 1 { fail("More than one table") }
			byte_of(&r)
			limited := unsigned(&r)
			m.table = make([]int, unsigned(&r))
			for &f in m.table { f = -1 }
			if limited != 0 { unsigned(&r) }
		case 5:
			limited := unsigned(&r)
			m.pages = unsigned(&r)
			if limited != 0 { unsigned(&r) }
		case 6:
			m.globals = make([]Global, count)
			for &g in m.globals { g.kind = Kind(byte_of(&r)); byte_of(&r); g.start = constant(&r) }
		case 7:
			list: [dynamic]Export
			for _ in 0 ..< count {
				name := text(&r)
				kind, index := byte_of(&r), unsigned(&r)
				if kind == 0 { append(&list, Export{name, index}) }
			}
			m.exports = list[:]
		case 8:
			fail("A start function is not supported")
		case 9:
			for _ in 0 ..< count {
				if unsigned(&r) != 0 { fail("Unknown kind of table entries") }
				at := int(constant(&r))
				entries := unsigned(&r)
				for i in 0 ..< entries { m.table[at + i] = unsigned(&r) }
			}
		case 10:
			for &f in m.functions[:count] {
				body := Reader{take(&r, unsigned(&r)), 0}
				locals: [dynamic]Kind
				entries := unsigned(&body)
				for _ in 0 ..< entries {
					n := unsigned(&body)
					kind := Kind(byte_of(&body))
					for _ in 0 ..< n { append(&locals, kind) }
				}
				code: [dynamic]Instruction
				for body.at < len(body.bytes) { append(&code, instruction(&body)) }
				f.locals, f.code = locals[:], code[:]
			}
		case 11:
			m.data = make([]Segment, count)
			for &s in m.data {
				if unsigned(&r) != 0 { fail("Unknown kind of data") }
				s.offset = int(constant(&r))
				s.bytes = take(&r, unsigned(&r))
			}
		case 12: // how many pieces of data there are
		case: fail("Unknown section", id)
		}
	}
	return
}

@(private = "file")
read_names :: proc(r: ^Reader, m: ^Module) {
	for r.at < len(r.bytes) {
		id := byte_of(r)
		part := Reader{take(r, unsigned(r)), 0}
		if id != 1 { continue }
		entries := unsigned(&part)
		for _ in 0 ..< entries {
			index := unsigned(&part) - len(m.imports)
			name := text(&part)
			if index >= 0 { m.functions[index].name = name }
		}
	}
}

@(private = "file")
instruction :: proc(r: ^Reader) -> (it: Instruction) {
	code := int(byte_of(r))
	if code == 0xfc { code = 0x100 + unsigned(r) }
	it.op = Op(code)
	#partial switch it.op {
	case .Block, .Loop, .If, .I32_Const, .I64_Const: it.a = signed(r)
	case .Br, .Br_If, .Call, .Local_Get, .Local_Set, .Local_Tee, .Global_Get, .Global_Set: it.a = i64(unsigned(r))
	case .Br_Table:
		it.labels = make([]int, unsigned(r) + 1)
		for &l in it.labels { l = unsigned(r) }
	case .Call_Indirect: it.a = i64(unsigned(r)); unsigned(r)
	case .Memory_Size, .Memory_Grow, .Memory_Fill: unsigned(r)
	case .Memory_Copy: unsigned(r); unsigned(r)
	case .F32_Const: it.float = f64((^f32)(raw_data(take(r, 4)))^)
	case .F64_Const: it.float = (^f64)(raw_data(take(r, 8)))^
	case .I32_Load ..= .I64_Store32: it.b = unsigned(r); it.a = i64(unsigned(r))
	case .Unreachable, .Nop, .Else, .End, .Return, .Drop, .Select, .I32_Eqz ..= .I64_Extend32_S, .I32_Trunc_Sat_F32_S ..= .I64_Trunc_Sat_F64_U:
	case: fail("Unknown instruction", code)
	}
	return
}

Op :: enum int {
	Unreachable = 0x00, Nop, Block, Loop, If, Else, End = 0x0b, Br, Br_If, Br_Table, Return, Call, Call_Indirect,
	Drop = 0x1a, Select,
	Local_Get = 0x20, Local_Set, Local_Tee, Global_Get, Global_Set,
	I32_Load = 0x28, I64_Load, F32_Load, F64_Load, I32_Load8_S, I32_Load8_U, I32_Load16_S, I32_Load16_U,
	I64_Load8_S, I64_Load8_U, I64_Load16_S, I64_Load16_U, I64_Load32_S, I64_Load32_U,
	I32_Store, I64_Store, F32_Store, F64_Store, I32_Store8, I32_Store16, I64_Store8, I64_Store16, I64_Store32,
	Memory_Size, Memory_Grow, I32_Const, I64_Const, F32_Const, F64_Const,
	I32_Eqz, I32_Eq, I32_Ne, I32_Lt_S, I32_Lt_U, I32_Gt_S, I32_Gt_U, I32_Le_S, I32_Le_U, I32_Ge_S, I32_Ge_U,
	I64_Eqz, I64_Eq, I64_Ne, I64_Lt_S, I64_Lt_U, I64_Gt_S, I64_Gt_U, I64_Le_S, I64_Le_U, I64_Ge_S, I64_Ge_U,
	F32_Eq, F32_Ne, F32_Lt, F32_Gt, F32_Le, F32_Ge, F64_Eq, F64_Ne, F64_Lt, F64_Gt, F64_Le, F64_Ge,
	I32_Clz, I32_Ctz, I32_Popcnt, I32_Add, I32_Sub, I32_Mul, I32_Div_S, I32_Div_U, I32_Rem_S, I32_Rem_U, I32_And, I32_Or, I32_Xor,
	I32_Shl, I32_Shr_S, I32_Shr_U, I32_Rotl, I32_Rotr,
	I64_Clz, I64_Ctz, I64_Popcnt, I64_Add, I64_Sub, I64_Mul, I64_Div_S, I64_Div_U, I64_Rem_S, I64_Rem_U, I64_And, I64_Or, I64_Xor,
	I64_Shl, I64_Shr_S, I64_Shr_U, I64_Rotl, I64_Rotr,
	F32_Abs, F32_Neg, F32_Ceil, F32_Floor, F32_Trunc, F32_Nearest, F32_Sqrt, F32_Add, F32_Sub, F32_Mul, F32_Div, F32_Min, F32_Max, F32_Copysign,
	F64_Abs, F64_Neg, F64_Ceil, F64_Floor, F64_Trunc, F64_Nearest, F64_Sqrt, F64_Add, F64_Sub, F64_Mul, F64_Div, F64_Min, F64_Max, F64_Copysign,
	I32_Wrap_I64, I32_Trunc_F32_S, I32_Trunc_F32_U, I32_Trunc_F64_S, I32_Trunc_F64_U, I64_Extend_I32_S, I64_Extend_I32_U,
	I64_Trunc_F32_S, I64_Trunc_F32_U, I64_Trunc_F64_S, I64_Trunc_F64_U,
	F32_Convert_I32_S, F32_Convert_I32_U, F32_Convert_I64_S, F32_Convert_I64_U, F32_Demote_F64,
	F64_Convert_I32_S, F64_Convert_I32_U, F64_Convert_I64_S, F64_Convert_I64_U, F64_Promote_F32,
	I32_Reinterpret_F32, I64_Reinterpret_F64, F32_Reinterpret_I32, F64_Reinterpret_I64,
	I32_Extend8_S, I32_Extend16_S, I64_Extend8_S, I64_Extend16_S, I64_Extend32_S,
	I32_Trunc_Sat_F32_S = 0x100, I32_Trunc_Sat_F32_U, I32_Trunc_Sat_F64_S, I32_Trunc_Sat_F64_U,
	I64_Trunc_Sat_F32_S, I64_Trunc_Sat_F32_U, I64_Trunc_Sat_F64_S, I64_Trunc_Sat_F64_U,
	Memory_Copy = 0x10a, Memory_Fill,
}
