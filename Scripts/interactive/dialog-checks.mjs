import assert from "node:assert/strict";
import { promisify } from "node:util";
import { execFile } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { createHash } from "node:crypto";
import { setTimeout as sleep } from "node:timers/promises";

const execute = promisify(execFile);

export const dialogRoutes = ["dialog-cold.zip", "dialog-first.zip", "dialog-next.zip"];

// Requires a logged-in macOS desktop and Accessibility permission for the test runner.
export async function checkDialogs({ app, start, records, browserFiles, digest, wait, label }) {
  const probe = process.env.VELODROP_DIALOG_PROBE;
  const press = name => execute(probe, [app, name, "press"]);
  const visible = name => execute(probe, [app, name]);
  const untilState = (name, state) => wait(name + " " + state,
    () => records().some(item => item.name === name && item.state === state));
  for (const [index, name] of dialogRoutes.slice(0, 2).entries()) {
    const before = performance.now();
    await start(name);
    await visible(name);
    await visible("Use VeloDrop");
    console.log(label, index ? "warm" : "cold", "click to actionable foreground dialog (ms):", Math.round(performance.now() - before));
    if (index === 1) {
      await press("Rename File");
      await execute(probe, [app, name, "edit", "edited-before-second.zip"]);
      await start(dialogRoutes[2]);
      await visible("More downloads to confirm: 1");
      // Text field remains in editing mode across the second request.
      await visible("edited-before-second.zip");
    }
    await press("Download in Browser");
    await untilState(name, "handedToBrowser");
  }
  await visible(dialogRoutes[2]);
  await press("Use VeloDrop");
  await untilState(dialogRoutes[2], "completed");
  for (const name of dialogRoutes.slice(0, 2)) {
    await wait("original browser saved " + name, () => existsSync(join(browserFiles, name)) &&
      createHash("sha256").update(readFileSync(join(browserFiles, name))).digest("hex") === digest);
  }
  await sleep(500);
  for (const name of dialogRoutes) assert.equal(records().filter(item => item.name === name).length, 1);
}
