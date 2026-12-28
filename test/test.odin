// Works through what the translation has to get right. The same file runs as WebAssembly in a browser's engine and as TypeScript in Clay; both
// must print the same.
package test

import "base:intrinsics"
import "core:fmt"
import "core:hash"
import "core:math"
import "core:math/bits"
import "core:math/linalg"
import "core:math/rand"
import "core:slice"
import "core:strings"

Shape :: union { Circle, Box }
Circle :: struct { radius: f32 }
Box :: struct { size: [2]f32, id: u64 }

area :: proc(s: Shape) -> f32 {
	switch v in s {
	case Circle: return math.PI * v.radius * v.radius
	case Box: return v.size.x * v.size.y + f32(v.id % 7)
	}
	return 0
}

@(private)
word :: proc(n: int) -> string {
	switch n % 9 { case 0: return "fizz"; case 1, 2: return "one or two"; case 3: return "駅"; case 4 ..= 6: return "some"; case 7: return "" }
	return "many"
}

wholes :: proc() {
	sum: u64 = 0xcbf29ce484222325
	values := [?]i64{0, 1, -1, 7, -7, 1 << 31, -(1 << 31), 1 << 32 + 5, max(i64), min(i64), 0x1234_5678_9abc_def0, -0x0fed_cba9_8765_4321}
	mix :: proc(sum: ^u64, v: u64) { sum^ = (sum^ ~ v) * 0x100000001b3 }
	for a in values {
		for b in values {
			mix(&sum, u64(a + b)); mix(&sum, u64(a - b)); mix(&sum, u64(a * b))
			if b != 0 && !(a == min(i64) && b == -1) { mix(&sum, u64(a / b)); mix(&sum, u64(a % b)) }
			if b != 0 { mix(&sum, u64(a) / u64(b)); mix(&sum, u64(a) % u64(b)) }
			s := uint(b & 63)
			mix(&sum, u64(a) << s); mix(&sum, u64(a >> s)); mix(&sum, u64(a) >> s)
			mix(&sum, u64(a < b) | u64(a <= b) << 1 | u64(u64(a) > u64(b)) << 2 | u64(u64(a) >= u64(b)) << 3 | u64(a == b) << 4)
			x, y := i32(a), i32(b)
			mix(&sum, u64(u32(x + y))); mix(&sum, u64(u32(x * y))); mix(&sum, u64(u32(x) >> (s & 31))); mix(&sum, u64(u32(x) << (s & 31)))
			if y != 0 && !(x == min(i32) && y == -1) { mix(&sum, u64(u32(x / y))); mix(&sum, u64(u32(x % y))); mix(&sum, u64(u32(x) / u32(y))); mix(&sum, u64(u32(x) % u32(y))) }
			fmt.assertf((a < b) == !(a >= b), "order")
		}
		constants(&sum, a)
		fmt.println(a, i32(a), u16(a), i8(a), f64(a), i64(f64(a) / 3), sum)
	}
}

// Copies and fills of all small sizes and some large ones, also onto themselves and at odd places.
copies :: proc() {
	sum: u64
	bytes := make([]u8, 4096)
	for size in ([]int{0, 1, 3, 4, 8, 12, 20, 60, 64, 65, 68, 128, 1000}) {
		for step in ([]int{-64, -12, -4, -3, 0, 1, 4, 8, 60, 100}) {
			for &b, i in bytes { b = u8(i * 7 + i / 251) }
			copy(bytes[1024 + step:][:size], bytes[1024:][:size])
			slice.fill(bytes[2048 + step:][:size], u8(size + step))
			for b, i in bytes { sum = (sum ~ u64(b) + u64(i)) * 0x100000001b3 }
		}
	}
	fmt.println("copies", sum)
}

// Sums that leave the 32 bits in every way, comparisons without a sign at its edges, and whole numbers around those that an f32 cannot hold.
STEP: int = 1
edges :: proc() {
	step := i32(intrinsics.volatile_load(&STEP)) // so that nothing is worked out before
	sum: u64
	mix :: proc(sum: ^u64, v: u32) { sum^ = (sum^ ~ u64(v)) * 0x100000001b3 }
	values := make([dynamic]i32)
	for near in ([]i32{min(i32), -16777216, 0, 100, 16777216, max(i32)}) { for by in i32(-2) ..= 2 { append(&values, near + by * step) } }
	pass_on :: #force_no_inline proc(a, b: i32) -> i32 { return a + b }
	for a in values {
		up, down, both: i32 = a, a, a
		for b in values {
			for up & 7 != 0 { up += 3 * step; mix(&sum, u32(up)) }
			up += 1; down -= 5; both += b
			many := a + b + up + down - both
			mix(&sum, u32(many)); mix(&sum, u32(pass_on(a - 1, b + 1))); mix(&sum, u32(pass_on(a - b, both + 7)))
			if up == down || many < a { mix(&sum, 1) }
			mix(&sum, u32(a + b < a) | u32(u32(a + b) < u32(a)) << 1)
		}
		u := u32(a)
		mix(&sum, u32(u < 100) | u32(u <= 100) << 1 | u32(u > 100) << 2 | u32(u >= 100) << 3 | u32(u < 0x7fff_ffff) << 4 | u32(u > 0x7fff_fffe) << 5 | u32(u >= 0x8000_0000) << 6 | u32(u + 3 < 7) << 7)
		mix(&sum, transmute(u32)f32(a)); mix(&sum, transmute(u32)f32(u))
		fmt.println(a, f64(f32(a)), f64(f32(u)), sum)
	}
}

// Arrays and records of a procedure's own: those that nobody else reaches, which become lists, and those that must stay in memory.
Planet :: struct { x, y, mass: f64 }
Mixed :: struct { at: f64, id: i32, small: u8 }
kept: ^i32
frames :: proc() {
	planets :: #force_no_inline proc(turns, start: int) -> f64 { // begins with constants, one of them -0
		all := [4]Planet{{1, -0.0, 2}, {0.1, 3, 4}, {-5, 1e300, 0.5}, {7, 8, 9}}
		for t in 0 ..< turns { for &a, i in all { for &b in all[i + 1:] { a.x += b.mass * 0.01; b.y -= a.x / f64(t + 2) } }; all[(t + start) & 3] = all[t & 3] }
		return all[start & 3].x + all[3].y + 1 / all[0].y
	}
	sieve :: #force_no_inline proc(n: int) -> (sum: i32) { // begins empty at each call, and is read before it is written
		seen: [64]i32
		for i in 0 ..< n { at := i * i & 63; sum = sum * 3 + seen[at]; seen[at] += i32(i) - 1 << 30 }
		for s, i in seen { if s != 0 { sum ~= s + i32(i) } }
		return
	}
	wide :: #force_no_inline proc(n: int) -> (sum: i64) {
		all: [9]i64
		for i in 0 ..< n { all[i % 9] = all[(i + 4) % 9] * 6364136223846793005 + i64(i) }
		for v in all { sum ~= v }
		return
	}
	single :: #force_no_inline proc(n: int) -> f32 { all: [6]f32; for i in 0 ..< n { all[i % 6] += f32(i) * 0.1 }; return all[n % 6] }
	mixed :: #force_no_inline proc(n: int) -> f64 {
		all: [5]Mixed
		for i in 0 ..< n { m := &all[i % 5]; m.at += f64(m.id); m.id += i32(i); m.small += 7 }
		return all[n % 5].at + f64(all[1].id) + f64(all[2].small)
	}
	first :: #force_no_inline proc(a: []i32) -> i32 { return a[0] + a[len(a) - 1] }
	lent :: #force_no_inline proc(n: int) -> i32 { all: [7]i32; for i in 0 ..< n { all[i % 7] += i32(i) }; return first(all[n % 7:]) }
	seen_by_all :: #force_no_inline proc(n: int) -> i32 { all: [7]i32; kept = &all[n % 7]; defer kept = nil; for i in 0 ..< n { all[i % 7] += 1; kept^ += 2 }; return all[n % 7] }
	nested :: #force_no_inline proc(n: int) -> i32 { // each call has its own
		all: [5]i32
		for i in 0 ..< n { all[i % 5] = i32(i * n) }
		below := nested(n - 1) if n > 0 else 0
		for a in all { below = below * 5 + a }
		return below
	}
	chosen :: #force_no_inline proc(n: int) -> (sum: f64) { // a pointer to either of two arrays, or to one outside
		@(static) outside := [4]f64{1, 2, 3, 4}
		one, two: [4]f64
		for i in 0 ..< n { p := &one if i % 3 == 0 else &two if i % 3 == 1 else &outside; p[i & 3] += f64(i); sum += p[(i + 1) & 3] }
		return
	}
	largest :: #force_no_inline proc(n: int) -> f64 { // a pointer that may be nil
		all: [8]f64
		best: ^f64
		for i in 0 ..< n { all[i & 7] = f64(i * 37 % 11); if best == nil || all[i & 7] > best^ { best = &all[i & 7] } }
		return best^ if best != nil else -1
	}
	n := intrinsics.volatile_load(&STEP) * 40
	for i in 0 ..< 3 { fmt.println("frames", planets(n, i), sieve(n + i), wide(n + i), single(n + i), mixed(n + i), lent(n + i), seen_by_all(n + i), nested(i * 6), chosen(n + i), largest((n + i) * i)) }
}

main :: proc() {
	edges()
	frames()
	wholes()
	copies()
	fmt.println("hashes", hash.fnv64a(transmute([]u8)string("Shinjuku")), hash.crc32(transmute([]u8)string("Shinjuku")), hash.murmur64a(transmute([]u8)string("Shinjuku")))
	state := rand.create(26)
	context.random_generator = rand.default_random_generator(&state)
	numbers := make([dynamic]int)
	for _ in 0 ..< 2000 { append(&numbers, rand.int_max(100000)) }
	slice.sort(numbers[:])
	total := 0
	for n, i in numbers { total += n * (i % 5) }
	fmt.println("sorted", numbers[0], numbers[1000], numbers[1999], total)
	names := make(map[string]int)
	for i in 0 ..< 500 { names[word(i * 7)] += i }
	for key in ([]string{"fizz", "one or two", "駅", "some", "", "many"}) { fmt.println(key, names[key]) }
	places := make(map[[2]i32]f64)
	for i in i32(0) ..< 300 { places[{i, i * i}] = f64(i) / 7 }
	fmt.println("map", len(places), places[{17, 289}], [2]i32{17, 288} in places)
	fmt.println("areas", area(Circle{2}), area(Box{{2, 3}, 12345678901234}), area(nil))
	fmt.println("nearest", math.round(f32(2.5)), math.floor(f64(-2.5)), math.trunc(f64(-2.7)), math.ceil(f32(0.2)), i32(area(Circle{-1.2}) * -1), u8(area(Circle{8})))
	q := linalg.quaternion_angle_axis_f32(1.1, linalg.normalize([3]f32{1, 2, 3}))
	v := linalg.quaternion_mul_vector3(q, [3]f32{1, 0, 0})
	m := linalg.matrix4_perspective_f32(1.2, 1.6, 0.1, 100) * linalg.matrix4_look_at_f32({4, 5, 6}, {0, 0, 0}, {0, 1, 0})
	p := m * [4]f32{v.x, v.y, v.z, 1}
	fmt.printf("turned %.4f %.4f %.4f seen %.3f %.3f %.3f\n", v.x, v.y, v.z, p.x, p.y, p.w)
	b := strings.builder_make()
	for i in 0 ..< 20 { fmt.sbprintf(&b, "%x-", i * i) }
	fmt.println(strings.to_string(b), strings.to_upper("shibuya"), strings.split("a,b,,c", ","))
}

// Its name is that of a field of the translation's own.
@(export)
left :: proc "c" (x: i32) -> i32 { return x / 2 }

// What the translator writes in place, as one side is known: shifts, turns, masks, products and divisions.
constants :: proc(sum: ^u64, a: i64) {
	mix :: proc(sum: ^u64, v: u64) { sum^ = (sum^ ~ v) * 0x100000001b3 }
	u := u64(a)
	mix(sum, u << 1); mix(sum, u << 31); mix(sum, u << 32); mix(sum, u << 33); mix(sum, u << 63)
	mix(sum, u >> 1); mix(sum, u >> 31); mix(sum, u >> 32); mix(sum, u >> 33); mix(sum, u >> 63)
	mix(sum, u64(a >> 1)); mix(sum, u64(a >> 31)); mix(sum, u64(a >> 32)); mix(sum, u64(a >> 33)); mix(sum, u64(a >> 63))
	mix(sum, bits.rotate_left64(u, 1)); mix(sum, bits.rotate_left64(u, 31)); mix(sum, bits.rotate_left64(u, 32)); mix(sum, bits.rotate_left64(u, 47)); mix(sum, bits.rotate_left64(u, -5))
	mix(sum, u & 0xffff_ffff); mix(sum, u & 0xffff_ffff_0000_0000); mix(sum, u & 0xff00); mix(sum, u | 0xffff_ffff); mix(sum, u ~ 0xffff_ffff_0000_0000)
	low, high := u & 0xffff_ffff, u >> 32
	mix(sum, low * 0x9e37_79b9); mix(sum, low * 0xffff_ffff); mix(sum, high * 3); mix(sum, low * high); mix(sum, low * low); mix(sum, (low * 0x85eb_ca6b) ~ (high * 0xc2b2_ae35))
	x, y := i32(a), u32(a)
	mix(sum, u64(u32(x / 7))); mix(sum, u64(u32(x % 7))); mix(sum, u64(u32(x / -3))); mix(sum, u64(y / 7)); mix(sum, u64(y % 5003)); mix(sum, u64(y / 0xffff_fff0)); mix(sum, u64(y % 0x8000_0001))
	mix(sum, u64(y < 100) | u64(y >= 0x8000_0000) << 1 | u64(y <= 0xffff_fff0) << 2 | u64(7 < y) << 3)
}
