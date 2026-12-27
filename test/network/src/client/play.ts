import "./main.client";
import type { Page } from "clay/test";
import { done } from "../../odin/client/odin";

export default async function play(page: Page): Promise<void> {
    await page.waitForFunction(() => done() !== 0);
    console.log("heard the server");
}
