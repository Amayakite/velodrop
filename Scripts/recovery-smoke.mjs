import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { createServer } from "node:http";
import { resolve, join } from "node:path";

const app = resolve(process.argv[2] ?? ".dist/VeloDrop.app");
const data = Buffer.alloc(12 * 1024 * 1024);
for (let i = 0; i < data.length; i++) data[i] = i % 251;
const hash = createHash("sha256").update(data).digest();
const mirrorRanges = [];
let expired = false;
const server = createServer((request, response) => {
  if (request.url === "/expire") { expired = true; response.end(); return; }
  if (expired && request.url === "/original") { response.writeHead(410).end(); return; }
  if (!["/original", "/mirror"].includes(request.url)) { response.writeHead(404).end(); return; }
  const range = request.headers.range?.match(/^bytes=(\d+)-(\d*)$/);
  const start = Number(range?.[1] ?? 0);
  const end = range?.[2] ? Number(range[2]) : data.length - 1;
  if (start > end || end >= data.length) { response.writeHead(416).end(); return; }
  if (request.url === "/mirror" && range) mirrorRanges.push([start, end]);
  response.writeHead(range ? 206 : 200, {
    "Content-Length": end - start + 1, "Accept-Ranges": "bytes",
    ...(range ? { "Content-Range": `bytes ${start}-${end}/${data.length}` } : {}),
    "Repr-Digest": `sha-256=:${hash.toString("base64")}:`,
  });
  let cursor = start;
  const timer = setInterval(() => {
    const next = Math.min(end + 1, cursor + 64 * 1024);
    response.write(data.subarray(cursor, next));
    cursor = next;
    if (cursor > end) { clearInterval(timer); response.end(); }
  }, 25);
  response.on("close", () => clearInterval(timer));
});

try {
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const test = spawn("swift", ["test", "--filter", "testResumeWithRenewedURL"], {
    stdio: "inherit",
    env: { ...process.env, VELODROP_ENGINE: join(app, "Contents/Helpers/aria2c"),
      VELODROP_RECOVERY_FIXTURE: "http://127.0.0.1:" + server.address().port,
      VELODROP_RECOVERY_SHA256: hash.toString("hex") },
  });
  const code = await new Promise((resolve, reject) => test.once("exit", resolve).once("error", reject));
  assert.equal(code, 0);
  assert.ok(mirrorRanges.some(([start, end]) => start === 0 && end === 0), "The app checked the replacement.");
  assert.ok(mirrorRanges.some(([start]) => start > 0), "The engine resumed from a nonzero byte offset.");
} finally {
  server.closeAllConnections();
  server.close();
}
