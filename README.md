# Odin for the Clay engine

Clay compiles only its own kind of TypeScript. This writes that TypeScript from Odin: Odin compiles a program to WebAssembly, and `translate` turns that into files that Clay takes as if somebody had written them. Clay still draws, plays sound and reads the mouse; the program asks it to through the Odin package `clay`.

Not made, sponsored or endorsed by the makers of [Clay Engine](https://clayengine.com). It has nothing to do with the layout library of the same name.

## Start

Windows only. It needs [Odin](https://odin-lang.org), the Visual Studio 2022 build tools, [node](https://nodejs.org), and Clay Engine with an account that is signed in (`clay login`).

    git clone https://github.com/drvova/odin-clay
    cd odin-clay
    .\make.ps1                                     makes odin-clay.exe; -Odin PATH if odin is not in PATH
    .\odin-clay.exe update                         writes the bindings for your Clay, about half a minute
    .\odin-clay.exe build examples\cube -run       starts the example

The bindings are not in this repository. They are made from the declarations of Clay, which its licence does not let others pass on, so each copy makes its own from the Clay that is installed. Do not commit them.

## Use

One program does everything. `.\make.ps1` builds it, `odin-clay.exe` without arguments lists what it can do.

    .\odin-clay.exe find particle emit             what has these words in its name or description
    .\odin-clay.exe show InstancedMesh.setMatrixAt a procedure, class or record with all it speaks of. Clay's own names work too
    .\odin-clay.exe rules                          how the bindings are to be used
    .\odin-clay.exe build examples\cube -run       the example: a cube to move about
    .\odin-clay.exe build G:\my-project            any Clay project whose Odin code is in its folder game\, or in that of -source:

`build` writes the project's folder `odin\`; never change what is in it. `main.ts` calls what the Odin code exports, see `examples\cube\main.ts`. `-checks` keeps Odin's checks of bounds and types, `-megabytes:N` sets how much memory the program has.

- An exported procedure with the name of one of Clay's hooks, such as `update` or `fixedUpdate`, is called by Clay itself every frame. Do not call it from TypeScript as well.
- Clay loads files only by names that stand in the program. The names of your assets (`"assets/..."`) are found in the Odin package that is built and in those it imports by a relative path, so write them out in full.
- A project can have its own functions in TypeScript: `foreign import engine "../src/engine"` takes them from that file, seen from the folder `odin\`. The file must not import anything from `odin\`. A string arrives as two numbers; `text` in `memory.ts` reads it. An `i64` arrives as its lower and its upper half.
- A project may hold several programs, such as one for a server and one for a client: `-source:game/player -output:odin/player`. Each has its own memory.
- A program without `prepare` that has `main`, `@(init)` procedures or globals that are computed must be started: call `_start` once.
- What takes long to set up belongs into `prepare :: proc "c" ()`, exported. It runs once while the program is built (with node), and the program starts with its results. It cannot call the engine.

## The engine in Odin

`import "../odin-clay/clay"` gives all that Clay offers to TypeScript, except what `clay\missing.txt` lists, which also tells what can be left out and cannot be given. Only what a program uses ends up in it. A call that is a single statement in TypeScript stands in the translated program itself; only one that has more to do, such as filling in what was left out, is a function. They come from Clay's declarations alone, and neither they nor the toolkit know anything of the projects that use them. Odin's compiler reads the generated files in `clay\`; a person or an agent asks the program.

`build` looks which Clay is installed. After an update of Clay it first writes the bindings again, from the declarations that this Clay has, and lets both compilers go through every procedure, for clients and for servers (half a minute). It says what is gone, changed and new. What Clay declares but its own compiler does not take goes into `clay\refused.txt` and is left out. The old bindings stay until the new ones have passed; `-old` builds with them meanwhile. If more than a tenth would be gone, it keeps the old ones and says so.

A new Clay should not need a new program:

- What the reader cannot read, or only half understands, is left out by itself, with the reason in `clay\missing.txt`. The rest is written as ever. So is what does not compile in Odin.
- `clay\rules.txt` holds what has to be known about Clay besides its declarations: its modules, which numbers are whole, types to take for others, texts to change before reading, and old names of what Clay renamed, so that programs need no change. The next `build` notices when it was changed and writes the bindings again.
- What a compiler takes only without the parameters that may be left out is offered without them; what it does not take even so has a second line with a star.
- A name stays in `clay\refused.txt` once it is there. To try it again with a newer Clay, take it out, also with the star, and run `update -force`.

Only when Clay keeps its declarations in other files, or when a new kind of type should be more than left out, does `tool\bind\` have to change.

- A class is a handle: `clay.Mesh{}` is none. A subclass goes where its parent is expected. The other way round ask first, `clay.is_mesh(object)`, and then write `clay.Mesh{object}`.
- `mesh_new(...)` makes one, `mesh_material(m)` reads a field and `mesh_set_material(m, x)` writes it. Where TypeScript has several ways to call something, the others end in what they take or in a number.
- What may be left out has a default. A record of options goes by pointer: `&{roughness = 0.4}`. A result that may be missing comes with an `ok`.
- What may be one of several records is a `union` of them: the states of an `Animator` are `clay.AnimatorStateClip{...}` or `clay.AnimatorStateBlend1D{...}`.
- A callback is a `proc "contextless"` whose first parameter is the `data` you gave with it. Events are connected where they are: `clay.humanoid_died_connect(h, heard, data)`. A listener is taken away with the same function and the same `data`, by the class that added it.
- What TypeScript keeps under names is asked for one by one: `size, ok := clay.model_handle_numbers(handle, "size")`. Where it wants such a record, give a list: `{{name = "Positions", value = buffer}}`.
- What gives one of several kinds is asked for each: `scene_background` gives a colour or not `ok`, `scene_background_texture` a texture or none.
- What a callback may change in a record it is given, it changes there: `vertex.color = {0, 1, 0}`.
- Texts, slices and pointers that come from Clay are overwritten after a while. Copy what you keep.
- Clay keeps an object as long as Odin has its handle. `clay.release(x)` gives one back that is made again and again; use it once and not afterwards.
- `clay\extra.odin` and `clay\extra.txt` hold by hand what Clay wants spelled out in each program: the values of shaders, messages between server and clients, numbers on objects and saved values. If a Clay does not take one of these, `update` says so and goes on without it.

## Limits

- It is much slower than Odin itself, see [Speed](#speed). Keep heavy loops in `prepare`, or spread them over frames: Clay stops a call after two seconds.
- Clay turns only files up to a certain size into machine code. The output is split for that, but procedures that call one another in a circle cannot be: of `core:fmt` a part stays slow. `clay compile --explain` lists such files in `native-failures.txt`.
- A number must lie at a multiple of its size, as it does unless a pointer or slice is cast from bytes. Otherwise the program stops with "typed array index out of bounds or not an integer". Read such numbers with `intrinsics.unaligned_load`, or build with `-unaligned` if a library does it (`core:hash` does); every access to memory then takes longer.
- `f32` arithmetic is done in `f64` and rounded when it is stored, so results may differ in the last digits. Do not compare floats for equality.
- No threads, SIMD, files or C libraries, and no imports of memory or tables.

## Speed

    .\bench.ps1

It does the same work in Odin and in TypeScript, in Clay and outside, checks that all come to the same results, and takes half a minute. The TypeScript is written by hand, step by step like the Odin. Milliseconds, the median, on a Ryzen 7 8745HX with Clay 0.5.10 and node 24:

![Milliseconds for the same work in Odin and in TypeScript, outside and inside Clay](bench/results.png)

| Work | Odin, native | Odin, WebAssembly in node | JavaScript in node | Odin in Clay | TypeScript in Clay | Odin / TypeScript in Clay |
|---|---:|---:|---:|---:|---:|---:|
| calls | 0.13 | 0.27 | 0.60 | 2.90 | 3.23 | 0.90 |
| sieve | 0.43 | 0.50 | 0.87 | 10.96 | 11.75 | 0.93 |
| hash | 0.56 | 0.64 | 0.64 | 6.32 | 8.03 | 0.79 |
| bodies | 0.26 | 0.27 | 0.31 | 3.45 | 1.96 | 1.76 |
| matrix | 0.20 | 0.22 | 0.35 | 7.24 | 8.77 | 0.83 |
| sort | 0.87 | 0.51 | 1.11 | 22.27 | 26.44 | 0.84 |
| map | 0.24 | 0.19 | 0.32 | 7.96 | 0.79 | 10.10 |
| engine | - | - | - | 0.38 | 0.15 | 2.57 |

In Clay, Odin is as fast as TypeScript or somewhat faster where both work on arrays and whole numbers. It is slower with records of `f64`, with calls of the engine (`engine` moves 1000 objects and reads where they are), and far slower with Odin's `map`.

What costs time in Clay is reading and writing memory: about 7 ns each time, whatever the type, while a local variable costs next to nothing. So in what runs every frame:

- An array of a procedure's own costs a quarter of that while only this procedure uses it, as it then becomes a list of Clay: all its numbers `f64`, or all `i32`, `int` or `i64`, no pointer or slice of it given to another procedure, and none of those that are called leads back here or calls the engine.
- Copy a record into a local, work on that and write it back once: `a := all[i]; ...; all[i] = a`.
- Read a field that is used several times into a variable. The compiler often cannot, as another pointer may lead to the same place.
- Use an array where the keys of a `map` are small numbers. Give a `map` its size when you make it, `make(map[K]V, size)`: filling it then takes half the time.

## Test

    .\test.ps1

It runs `test\test.odin` as WebAssembly in node and as TypeScript in Clay and compares what they print, tries the bindings and the messages between a server and a client in Clay, then uses the example without a window.

## Licence

[MIT](LICENSE). It covers what is in this repository, not Clay Engine nor the bindings that are made from its declarations: for those the terms of Clay apply.
