// Work of several kinds, the same step by step as in ../kernels.ts. Each gives a number that shows that it did the same.
package kernels

import "core:math"

Kernel :: struct { name: string, run: proc() -> f64 }
ALL := [?]Kernel{{"calls", calls}, {"sieve", sieve}, {"hash", hash}, {"bodies", bodies}, {"matrix", matrix_product}, {"sort", sort}, {"map", counts}}

// Many small calls.
calls :: proc() -> f64 { return f64(fib(25)) }
fib :: proc(n: i32) -> i32 { return n if n < 2 else fib(n - 1) + fib(n - 2) }

// Bytes, read and written one by one.
SIEVE :: 300_000
composite: [SIEVE]u8
sieve :: proc() -> f64 {
	for &c in composite { c = 0 }
	count := 0
	for i in 2 ..< SIEVE {
		if composite[i] != 0 { continue }
		count += 1
		for j := i * 2; j < SIEVE; j += i { composite[j] = 1 }
	}
	return f64(count)
}

// Whole numbers of 32 bits that overflow.
hash :: proc() -> f64 {
	h: u32 = 2166136261
	for i in u32(0) ..< 500_000 { h = (h ~ (i & 255)) * 16777619; h ~= h >> 13 }
	return f64(h)
}

// Records of f64: planets that pull at one another.
Body :: struct { x, y, z, vx, vy, vz, mass: f64 }
bodies :: proc() -> f64 {
	all: [5]Body
	for &b, i in all { k := f64(i); b = {k * 3, k * k, k * 0.5, 0.1 * k, 0.2, -0.1 * k, 1 + k} }
	for _ in 0 ..< 5000 {
		for &a, i in all {
			for &b in all[i + 1:] {
				dx, dy, dz := a.x - b.x, a.y - b.y, a.z - b.z
				d := dx * dx + dy * dy + dz * dz + 0.01
				pull := 0.001 / (d * math.sqrt(d))
				a.vx -= dx * b.mass * pull; a.vy -= dy * b.mass * pull; a.vz -= dz * b.mass * pull
				b.vx += dx * a.mass * pull; b.vy += dy * a.mass * pull; b.vz += dz * a.mass * pull
			}
		}
		for &b in all { b.x += b.vx * 0.001; b.y += b.vy * 0.001; b.z += b.vz * 0.001 }
	}
	return all[0].x + all[1].y + all[4].z
}

// f32 in arrays.
SIDE :: 80
left, right, product: [SIDE * SIDE]f32
matrix_product :: proc() -> f64 {
	for i in 0 ..< SIDE * SIDE { left[i] = f32(i % 7); right[i] = f32(i % 5) }
	for row in 0 ..< SIDE {
		for column in 0 ..< SIDE {
			sum: f32
			for k in 0 ..< SIDE { sum += left[row * SIDE + k] * right[k * SIDE + column] }
			product[row * SIDE + column] = sum
		}
	}
	total: f64
	for p in product { total += f64(p) }
	return total
}

// Comparing and swapping: a heap sort.
MANY :: 20_000
numbers: [MANY]i32
sort :: proc() -> f64 {
	seed: u32 = 1
	for &n in numbers { seed = seed * 1664525 + 1013904223; n = i32(seed >> 8) }
	for i := MANY / 2 - 1; i >= 0; i -= 1 { sink(i, MANY) }
	for end := MANY - 1; end > 0; end -= 1 {
		numbers[0], numbers[end] = numbers[end], numbers[0]
		sink(0, end)
	}
	for i in 1 ..< MANY { if numbers[i - 1] > numbers[i] { return -1 } }
	return f64(numbers[MANY / 2])
}
sink :: proc(from, end: int) {
	at := from
	for {
		child := at * 2 + 1
		if child >= end { return }
		if child + 1 < end && numbers[child + 1] > numbers[child] { child += 1 }
		if numbers[at] >= numbers[child] { return }
		numbers[at], numbers[child] = numbers[child], numbers[at]
		at = child
	}
}

// The map of the language.
counts :: proc() -> f64 {
	seen: map[i32]i32
	defer delete(seen)
	for i in i32(0) ..< 20_000 { seen[i * 7919 % 5003] += i & 3 }
	total: i32
	for i in i32(0) ..< 5003 { total += seen[i] * (i & 7) }
	return f64(total)
}
