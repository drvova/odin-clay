// Works through what the translation has to get right. The same file runs as WebAssembly in a browser's engine and as TypeScript in Clay; both
// must print the same.
package test

import "core:fmt"
import "core:hash"
import "core:math"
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
		fmt.println(a, i32(a), u16(a), i8(a), f64(a), i64(f64(a) / 3), sum)
	}
}

main :: proc() {
	wholes()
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
