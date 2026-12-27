// Uses the example without a window: clay test play.test.ts
import { scene } from "clay";
import { expect } from "clay/test";
import type { Page } from "clay/test";
import "./main";

export default async function play(page: Page): Promise<void> {
    await page.waitForTimeout(200);
    const cube = scene.getObjectByName("cube")!;
    expect(cube.position.x).toBe(0);
    const turned = cube.quaternion.w;
    await page.keyboard.down("ArrowRight");
    await page.waitForTimeout(500);
    await page.keyboard.up("ArrowRight");
    console.log("moved", cube.position.x.toFixed(2));
    expect(cube.position.x).toBeGreaterThan(0.8);
    expect(cube.position.x).toBeLessThan(1.2);
    expect(cube.quaternion.w).not.toBe(turned);
    await page.mouse.click(200, 200);
    await page.waitForTimeout(100);
    await page.screenshot({ path: "cube.png" });
}
