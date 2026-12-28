// Declarations as no Clay has written them yet, among ordinary ones. test.ps1 looks at what comes of them.
declare module "clay" {
    export class Lamp {
        constructor(power?: number);
        brightness: number;
        glow: number satisfies Range<0, 1>;
        fade(from: number, to: number) until number;
        signal<|T|>(kind: T): void;
        turn(angle: number): void;
        shine(level: Amount): void;
        steps(howMany: number): void;
    }
    export using Pool { a: 1; b: { c: 2 } }
    export function before(x: number): number;
    export function odd(x: number ~> string): void;
    export function after(x: number): number;
    export pipeline function swapped(x: number): number;
    export type Broken = @@ { a: number } @@;
    export function last(b: Broken): void;
    export function count_all(): number;
    export type Shape = { kind: "round"; radius: number } | { kind: "flat"; width: number; name?: string };
    export function draw(shape: Shape): void;
}
