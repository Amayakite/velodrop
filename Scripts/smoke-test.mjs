import { checkDialogs, dialogRoutes } from "./interactive/dialog-checks.mjs";
import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdtempSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createServer, request as httpRequest } from "node:http";
import { homedir, tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";

const app = resolve(process.argv[2] ?? ".dist/VeloDrop.app");
const browserID = process.env.VELODROP_BROWSER ?? "edge";
const browserName = { edge: "Microsoft Edge", chrome: "Google Chrome" }[browserID];
assert.ok(browserName, "Set VELODROP_BROWSER to chrome or edge.");
const binary = process.env.VELODROP_BROWSER_BINARY ?? `/Applications/${browserName}.app/Contents/MacOS/${browserName}`;
const here = mkdtempSync(join(tmpdir(), "velodrop-smoke-"));
const profile = join(here, "profile");
const home = join(here, "app-data");
const nativeDownloads = join(here, "native");
const browserDownloads = join(here, "browser");
const hostName = "com.amayakite.velodrop.smoke_" + crypto.randomUUID().replaceAll("-", "");
const support = browserID === "chrome" ? "Google/Chrome" : "Microsoft Edge";
const hostDir = join(homedir(), "Library/Application Support", support, "NativeMessagingHosts");
const hostManifest = join(hostDir, hostName + ".json");
const profileHostDir = join(profile, "NativeMessagingHosts");
const profileHostManifest = join(profileHostDir, hostName + ".json");
const env = { ...process.env, VELODROP_DATA: home, VELODROP_DESTINATION: nativeDownloads };
const smokeLocale = process.env.VELODROP_SMOKE_LOCALE;
const appLog = [];
const browserLog = [];
const calls = [];
const proxied = [];
let liveParallelRequests = 0;
let peakParallelRequests = 0;
const downloadSize = 28 * 1024 * 1024;
const payload = Buffer.alloc(downloadSize);
for (let i = 0; i < payload.length; i++) payload[i] = i % 251;
const digest = createHash("sha256").update(payload).digest("hex");

function child(binary, args, options, output) {
  const process = spawn(binary, args, options);
  process.stderr?.on("data", data => output.push(String(data)));
  process.on("error", error => output.push(String(error)));
  return process;
}

const fixture = createServer((request, response) => {
  if (request.url === "/") {
    response.writeHead(200, { "Content-Type": "text/html" });
    response.end("<!doctype html><title>VeloDrop smoke fixture</title>");
    return;
  }

  const route = new URL(request.url, "http://127.0.0.1").pathname.slice(1);
  if (!["parallel.zip", "fallback.zip", "signed.zip", "bridge-unavailable.zip", "restart.zip",
    ...dialogRoutes, "site-excluded.zip", "confirmed-cancel.zip", "confirmed-save.zip",
    "authenticated.zip", "captured-headers.zip", "redirect.zip", "redirect-target.zip"].includes(route)) {
    response.writeHead(404).end();
    return;
  }
  // Browsers always send Accept-Encoding. VeloDrop's engine does not, and it no
  // longer sends aria2's Want-Digest header either.
  const browser = Boolean(request.headers["accept-encoding"]);
  const hasSession = request.headers.cookie === "vd_fixture=allowed";
  if (["authenticated.zip", "captured-headers.zip"].includes(route) && !hasSession) {
    response.writeHead(403).end();
    return;
  }
  if (route === "redirect.zip") {
    response.writeHead(hasSession ? 302 : 403, { Location: "/redirect-target.zip" }).end();
    return;
  }
  if (route === "redirect-target.zip" && (request.headers.cookie || request.headers.authorization ||
      request.headers["x-velodrop-request-url"])) {
    response.writeHead(403).end();
    return;
  }
  const match = /^bytes=(\d+)-(\d*)$/.exec(request.headers.range ?? "");
  calls.push({
    route, browser, range: request.headers.range, since: Date.now(),
    wantDigest: Boolean(request.headers["want-digest"]), referer: request.headers.referer,
    userAgent: request.headers["user-agent"],
  });
  if (route === "parallel.zip" && !browser) {
    liveParallelRequests += 1;
    peakParallelRequests = Math.max(peakParallelRequests, liveParallelRequests);
    response.once("close", () => { liveParallelRequests -= 1; });
  }
  if (["fallback.zip", "signed.zip"].includes(route) && !browser) {
    response.writeHead(403).end();
    return;
  }
  const headers = {
    "Content-Type": "application/zip",
    "Content-Disposition": "attachment; filename=" + route,
    "Accept-Ranges": "bytes",
    "ETag": '"download-v1"',
  };
  const start = match ? Number(match[1]) : 0;
  const end = match?.[2] ? Math.min(Number(match[2]), payload.length - 1) : payload.length - 1;
  if (start > end) {
    response.writeHead(416, { "Content-Range": "bytes */" + payload.length }).end();
    return;
  }
  headers["Content-Length"] = end - start + 1;
  if (match) headers["Content-Range"] = `bytes ${start}-${end}/${payload.length}`;
  response.writeHead(match ? 206 : 200, headers);
  let offset = start;
  const timer = setInterval(() => {
    const next = Math.min(end + 1, offset + 128 * 1024);
    if (next > offset) response.write(payload.subarray(offset, next));
    offset = next;
    if (offset > end) {
      clearInterval(timer);
      response.end();
    }
  }, route === "restart.zip" ? 65 : 24);
  response.on("close", () => clearInterval(timer));
});

const proxy = createServer((incoming, outgoing) => {
  const url = URL.parse(incoming.url);
  if (url?.hostname !== "127.0.0.1" || Number(url.port) !== fixture.address().port) {
    outgoing.writeHead(403).end();
    return;
  }
  proxied.push(url.pathname);
  const forward = httpRequest(url, { method: incoming.method, headers: incoming.headers }, response => {
    outgoing.writeHead(response.statusCode, response.headers);
    response.pipe(outgoing);
  });
  forward.on("error", () => outgoing.destroy());
  outgoing.on("close", () => forward.destroy());
  incoming.pipe(forward);
});

function records() {
  const dir = join(home, "Transfers");
  if (!existsSync(dir)) return [];
  return readdirSync(dir).filter(name => name.endsWith(".json"))
    .map(name => JSON.parse(readFileSync(join(dir, name), "utf8")));
}

async function waitFor(label, evaluate, timeout = 25_000) {
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    const result = await evaluate();
    if (result) return result;
    await sleep(100);
  }
  throw new Error("Timed out waiting for " + label);
}

function sha256(file) {
  return createHash("sha256").update(readFileSync(file)).digest("hex");
}

async function shutdown(process) {
  if (!process || process.exitCode !== null || process.signalCode !== null) return;
  process.kill("SIGTERM");
  await Promise.race([new Promise(resolve => process.once("exit", resolve)), sleep(2500)]);
  if (process.exitCode === null && process.signalCode === null) process.kill("SIGKILL");
}

function nativeMessage(request) {
  const body = Buffer.from(JSON.stringify(request));
  const length = Buffer.alloc(4);
  length.writeUInt32LE(body.length);
  const raw = execFileSync(join(app, "Contents/Helpers/VeloBridge"), [], {
    input: Buffer.concat([length, body]), env,
  });
  assert.equal(raw.readUInt32LE(0), raw.length - 4);
  return JSON.parse(raw.subarray(4));
}

class CDP {
  sequence = 0;
  pending = new Map();
  buffer = "";

  constructor(browser) {
    this.browser = browser;
    this.input = browser.stdio[3];
    this.input.on("error", () => {});
    browser.stdio[4].setEncoding("utf8").on("data", data => {
      this.buffer += data;
      const messages = this.buffer.split("\0");
      this.buffer = messages.pop();
      for (const message of messages) {
        const reply = JSON.parse(message);
        this.pending.get(reply.id)?.(reply);
      }
    });
  }

  async send(method, params = {}, sessionId) {
    const id = ++this.sequence;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(method + " did not respond"));
      }, 9000);
      this.pending.set(id, reply => {
        clearTimeout(timer);
        this.pending.delete(id);
        if (reply.error) reject(new Error(method + " " + reply.error.message));
        else resolve(reply.result);
      });
      this.input.write(JSON.stringify({ id, method, params, sessionId }) + "\0", error => {
        if (!error) return;
        clearTimeout(timer);
        this.pending.delete(id);
        reject(error);
      });
    });
  }

  async tab(url) {
    const { targetId } = await this.send("Target.createTarget", { url });
    const { sessionId } = await this.send("Target.attachToTarget", { targetId, flatten: true });
    return sessionId;
  }

  async run(session, expression, userGesture = false) {
    const reply = await this.send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true, userGesture }, session);
    if (reply.exceptionDetails) throw new Error(reply.exceptionDetails.exception?.description ?? reply.exceptionDetails.text);
    return reply.result.value;
  }
}

const desktopBinary = join(app, "Contents/MacOS/VeloDrop");
function runningDesktop() {
  const list = execFileSync("ps", ["-axo", "pid=,comm="], { encoding: "utf8" });
  for (const line of list.split("\n")) {
    const match = /^\s*(\d+)\s+(.+)$/.exec(line);
    if (match?.[2] === desktopBinary) return Number(match[1]);
  }
  return null;
}

let desktop;
let launchedDesktop;
let requestedDesktopLaunch = false;
let browser;
let cdp;
let registered = false;
try {
  assert.ok(existsSync(binary), browserName + " is required for the browser smoke test.");
  assert.ok(existsSync(app), "Run Scripts/package.sh before testing.");
  await new Promise(resolve => fixture.listen(0, "127.0.0.1", resolve));
  await new Promise(resolve => proxy.listen(0, "127.0.0.1", resolve));
  const base = "http://127.0.0.1:" + fixture.address().port;
  const extensionFolder = browserID === "edge" ? "EdgeExtension" : "VeloDropExtension";
  const extension = join(here, "extension");
  cpSync(join(app, "Contents/Resources", extensionFolder), extension, { recursive: true, dereference: true });
  const manifest = JSON.parse(readFileSync(join(extension, "manifest.json")));
  assert.equal(manifest.name, "VeloDrop");
  const id = createHash("sha256").update(Buffer.from(manifest.key, "base64")).digest("hex").slice(0, 32)
    .replace(/[0-9a-f]/g, value => String.fromCharCode(97 + parseInt(value, 16)));

  const worker = join(extension, "worker.js");
  const original = readFileSync(worker, "utf8");
  const adapted = original.replace('const host = "com.amayakite.velodrop";', 'const host = "' + hostName + '";');
  assert.notEqual(adapted, original, "Use only the test's temporary host.");
  writeFileSync(worker, adapted);
  mkdirSync(hostDir, { recursive: true });
  const host = {
    name: hostName,
    description: "VeloDrop smoke test",
    type: "stdio",
    path: join(app, "Contents/Helpers/VeloBridge"),
    allowed_origins: ["chrome-extension://" + id + "/"],
  };
  writeFileSync(hostManifest, JSON.stringify(host), { flag: "wx" });
  registered = true;
  mkdirSync(profileHostDir, { recursive: true });
  writeFileSync(profileHostManifest, JSON.stringify(host));

  // Takeover rules belong to the app now. The bridge reads this file, so write
  // it before the browser starts, and keep argument-domain overrides aligned so a
  // developer's real preferences cannot leak into the test run.
  const rules = { enabled: true, minimumMiB: 2, excludedHosts: "", reuseSessionHeaders: true };
  const writeRules = change => writeFileSync(join(home, "browser-rules.json"),
    JSON.stringify({ ...rules, ...change }));
  mkdirSync(home, { recursive: true });
  writeRules({});

  const startDesktop = () => child(desktopBinary, [
    "-confirmBrowserDownloads", "NO",
    "-showWindowOnCapture", "NO",
    "-browserTakeoverEnabled", "YES",
    "-browserMinimumMiB", "2",
    "-browserExcludedHosts", "",
    "-browserReuseSessionHeaders", "YES",
  ], { env: { ...env, VELODROP_BACKGROUND_LAUNCH: "1" } }, appLog);
  assert.equal(runningDesktop(), null, "Quit the packaged test build before running this test.");
  assert.equal(nativeMessage({ action: "ping" }).ok, true);

  const profileDefault = join(profile, "Default");
  mkdirSync(profileDefault, { recursive: true });
  writeFileSync(join(profileDefault, "Preferences"), JSON.stringify({
    profile: { default_content_setting_values: { automatic_downloads: 1 } },
    download: { default_directory: browserDownloads, prompt_for_download: false, directory_upgrade: true },
  }));

  browser = child(binary, [
    "--headless=new", "--no-first-run", "--no-default-browser-check", "--disable-background-networking",
    "--remote-debugging-pipe", "--enable-unsafe-extension-debugging", "--user-data-dir=" + profile,
    "--load-extension=" + extension,
    ...(smokeLocale ? ["--lang=" + smokeLocale, "-AppleLanguages", "(" + smokeLocale + ")"] : []),
  ], { env, stdio: ["ignore", "ignore", "pipe", "pipe", "pipe"] }, browserLog);
  cdp = new CDP(browser);
  await cdp.send("Browser.getVersion");
  let loaded;
  try {
    loaded = await cdp.send("Extensions.loadUnpacked", { path: extension });
  } catch (error) {
    console.log(String(error));
  }
  assert.ok(!loaded || loaded.id === id, "The loaded extension matches the native host.");
  const page = await cdp.tab(base);
  const popup = await cdp.tab("chrome-extension://" + id + "/popup.html");
  await waitFor("extension popup loaded", () =>
    cdp.run(popup, 'typeof globalThis.chrome?.runtime?.sendNativeMessage === "function"'), 8000);
  const connectionReply = await cdp.run(popup, `chrome.runtime.sendNativeMessage(
    ${JSON.stringify(hostName)}, { action: "ping", extensionVersion: chrome.runtime.getManifest().version }
  ).catch(error => ({ error: String(error) }))`);
  assert.equal(connectionReply.ok, true, JSON.stringify(connectionReply));
  assert.equal(connectionReply.version, manifest.version);
  await waitFor("extension connection", async () =>
    (await cdp.run(popup, 'document.querySelector("#status")?.dataset.connected')) === "true", 8000);
  const connectionFile = join(home, "Browsers", browserID + "-connection.json");
  await waitFor("browser identity receipt", () => existsSync(connectionFile), 8000);
  const connection = JSON.parse(readFileSync(connectionFile));
  assert.equal(connection.extensionVersion, manifest.version);
  const popupLabels = await cdp.run(popup, `({
    language: document.documentElement.lang,
    takeover: document.querySelector("#takeover").textContent,
    connection: document.querySelector("#status").textContent,
    hasSettingsControls: Boolean(document.querySelector("input, textarea, #enabled, #hosts")),
  })`);
  assert.equal(popupLabels.hasSettingsControls, false, "The popup only reports bridge status.");
  if (smokeLocale) assert.equal(popupLabels.language, smokeLocale);
  if (popupLabels.language === "zh-CN") {
    assert.equal(popupLabels.takeover, "自动接管已开启");
    assert.equal(popupLabels.connection, "已连接到 VeloDrop");
  } else if (popupLabels.language.startsWith("en")) {
    assert.equal(popupLabels.takeover, "Takeover on");
    assert.equal(popupLabels.connection, "Connected to VeloDrop");
  } else {
    assert.ok(popupLabels.takeover && popupLabels.connection);
  }
  console.log(browserName + " connected to the native host (" + popupLabels.language + ").");

  const start = route => cdp.run(page, `(() => {
    const link = document.createElement("a"); link.href = ${JSON.stringify(base + "/" + route)};
    document.body.appendChild(link); link.click(); link.remove(); return true;
  })()`, true);
  const browserState = route => cdp.run(popup, `chrome.downloads.search({}).then(
    items => items.find(item => item.url.endsWith(${JSON.stringify("/" + route)})))
  `);

  requestedDesktopLaunch = true;
  if (process.env.VELODROP_DIALOG_PROBE) {
    await checkDialogs({ app, start, records, browserFiles: browserDownloads, digest, wait: waitFor, label: browserName });
    const pid = runningDesktop();
    assert.ok(pid);
    process.kill(pid, "SIGTERM");
    await waitFor("dialog app exit", () => !runningDesktop());
  }
  desktop = startDesktop();
  await waitFor("test desktop startup", runningDesktop);
  await start("parallel.zip");
  launchedDesktop = await waitFor("desktop running during takeover", runningDesktop);
  await waitFor("original browser item removed before completion", async () =>
    calls.some(call => call.route === "parallel.zip" && !call.browser) &&
    !(await browserState("parallel.zip")) &&
    !records().some(item => item.name === "parallel.zip" && item.state === "completed")
  );
  await waitFor("segmented download", () => new Set(calls.filter(
    call => call.route === "parallel.zip" && !call.browser && call.range).map(call => call.range)).size >= 2);
  await waitFor("downloaded file", () => records().some(item => item.name === "parallel.zip" && item.state === "completed"));
  await waitFor("successful takeover cleared from the browser", async () => !(await browserState("parallel.zip")));
  assert.ok(peakParallelRequests >= 2, "Segment requests overlap in time.");
  assert.equal(records().find(item => item.name === "parallel.zip").sourceBrowser, browserID);
  assert.equal(sha256(join(nativeDownloads, "parallel.zip")), digest);
  assert.equal(existsSync(join(browserDownloads, "parallel.zip")), false);
  const nativeCalls = calls.filter(call => call.route === "parallel.zip" && !call.browser);
  assert.ok(nativeCalls.every(call => !call.wantDigest), "VeloDrop does not send aria2's Want-Digest header.");
  assert.ok(nativeCalls.every(call => !/aria2/i.test(call.userAgent ?? "")), "VeloDrop sends the browser user agent.");
  assert.ok(nativeCalls.some(call => call.referer === base + "/"), "VeloDrop sends the page origin as Referer.");
  console.log(`VeloDrop took over, aria2 used ${peakParallelRequests} concurrent requests, and the final SHA-256 matched.`);

  await start("fallback.zip");
  await waitFor("aria2 rejection", () => calls.some(call => call.route === "fallback.zip" && !call.browser));
  await waitFor("browser retried the original URL", async () => (await browserState("fallback.zip"))?.state === "complete");
  assert.equal(sha256(join(browserDownloads, "fallback.zip")), digest);
  assert.equal(existsSync(join(nativeDownloads, "fallback.zip")), false);
  assert.ok(records().some(item => item.name === "fallback.zip" && item.state === "failed"));
  assert.equal((await browserState("fallback.zip")).byExtensionId, id);
  console.log("After the server rejected aria2, the browser retried the original URL and saved identical bytes.");

  const signedRoute = "signed.zip?ticket=fixture";
  await start(signedRoute);
  const pausedOriginal = await waitFor("original signed download paused", async () => {
    const item = await browserState(signedRoute);
    return item?.paused ? item : null;
  });
  await waitFor("browser resumed the original signed download", async () => {
    const item = await browserState(signedRoute);
    return item?.id === pausedOriginal.id && item.state === "complete";
  });
  assert.equal(sha256(join(browserDownloads, "signed.zip")), digest);
  console.log("The browser resumed the original signed download and the SHA-256 matched.");

  const networkGranted = await cdp.run(popup, `chrome.permissions.contains({
    permissions: ["proxy"], origins: ["http://*/*", "https://*/*"]
  })`);
  if (networkGranted) {
    await cdp.run(page, 'document.cookie = "vd_fixture=allowed; Path=/"');
    await start("captured-headers.zip");
    const captured = await waitFor("browser request forwarded to VeloDrop", () => records()
      .find(item => item.name === "captured-headers.zip" && item.state === "completed"));
    assert.ok(captured.browserHeaderNames.includes("Cookie"));
    assert.equal(JSON.stringify(captured).includes("vd_fixture"), false);
    assert.equal(sha256(join(nativeDownloads, "captured-headers.zip")), digest);
    console.log("Request capture forwarded the test session cookie to the original URL.");
  }

  const authenticatedID = crypto.randomUUID();
  assert.equal(nativeMessage({
    action: "submit", id: authenticatedID, name: "authenticated.zip", size: downloadSize,
    url: base + "/authenticated.zip", source: base + "/authenticated.zip?token=discard",
    headers: { Cookie: "vd_fixture=allowed" },
    proxy: { mode: "fixed", endpoint: "http://127.0.0.1:" + proxy.address().port },
  }).ok, true);
  const authenticated = await waitFor("scoped browser header with an HTTP proxy", () => records()
    .find(item => item.name === "authenticated.zip" && item.state === "completed"));
  assert.ok(proxied.includes("/authenticated.zip"));
  assert.equal(sha256(join(nativeDownloads, "authenticated.zip")), digest);
  assert.equal(authenticated.sourceURL, base + "/authenticated.zip");
  assert.deepEqual(authenticated.browserHeaderNames, ["Cookie"]);
  assert.equal(JSON.stringify(authenticated).includes("vd_fixture"), false);

  assert.equal(nativeMessage({
    action: "submit", id: crypto.randomUUID(), name: "redirect.zip", size: downloadSize,
    url: base + "/redirect.zip", headers: { Cookie: "vd_fixture=allowed", Authorization: "Bearer fixture" },
  }).ok, true);
  await waitFor("redirect without browser credentials", () => records()
    .some(item => item.name === "redirect.zip" && item.state === "completed"));
  assert.equal(sha256(join(nativeDownloads, "redirect.zip")), digest);
  console.log("Scoped browser headers and HTTP proxy worked, and a redirected request received neither credential.");

  writeRules({ excludedHosts: "127.0.0.1" });
  await start("site-excluded.zip");
  await waitFor("excluded site left in the browser", async () => (await browserState("site-excluded.zip"))?.state === "complete");
  assert.equal(records().some(item => item.name === "site-excluded.zip"), false);
  writeRules({});
  const diagnostic = await cdp.run(popup, 'chrome.storage.session.get("skippedRule")');
  assert.equal(diagnostic.skippedRule.reason, "skipSite");
  assert.deepEqual(Object.keys(diagnostic.skippedRule).sort(), ["at", "reason"]);
  console.log("The excluded site downloaded in the browser and the extension identified the site rule.");

  const restartID = crypto.randomUUID();
  assert.equal(nativeMessage({
    action: "submit", id: restartID, name: "restart.zip", size: downloadSize, url: base + "/restart.zip",
  }).ok, true);
  await waitFor("persisted partial data", () => records().some(item => item.name === "restart.zip" && item.received > 2 * 1024 * 1024));
  process.kill(launchedDesktop, "SIGTERM");
  await waitFor("desktop exit", () => runningDesktop() === null);
  launchedDesktop = undefined;
  const startOfRestart = Date.now();
  desktop = startDesktop();
  await waitFor("resume after relaunch", () => records().some(item => item.name === "restart.zip" && item.state === "completed"));
  assert.ok(calls.some(call => call.route === "restart.zip" && !call.browser &&
    call.since >= startOfRestart && /^bytes=[1-9]/.test(call.range ?? "")));
  assert.equal(sha256(join(nativeDownloads, "restart.zip")), digest);
  console.log("Relaunch resumed the partial file using nonzero range offsets; SHA-256 matched.");

  writeFileSync(hostManifest, JSON.stringify({ ...host, path: "/usr/bin/false" }));
  writeFileSync(profileHostManifest, JSON.stringify({ ...host, path: "/usr/bin/false" }));
  await start("bridge-unavailable.zip");
  await waitFor("browser download without the native host", async () =>
    (await browserState("bridge-unavailable.zip"))?.state === "complete");
  assert.equal(statSync(join(browserDownloads, "bridge-unavailable.zip")).size, downloadSize);
  assert.equal(calls.some(call => call.route === "bridge-unavailable.zip" && !call.browser), false);
  console.log("Without the native host, the browser completed the file on its own.");

  await waitFor("idle aria2 process exit", () => {
    const processList = execFileSync("ps", ["-axo", "ppid,comm"], { encoding: "utf8" });
    return !processList.split("\n").some(line => new RegExp("^\\s*" + desktop.pid + "\\s+.*aria2c$").test(line));
  });
  const usage = execFileSync("ps", ["-o", "rss=,pcpu=", "-p", String(desktop.pid)], { encoding: "utf8" }).trim().split(/\s+/);
  const footprint = child("footprint", ["-p", String(desktop.pid)], { stdio: ["ignore", "pipe", "ignore"] }, []);
  let report = "";
  footprint.stdout.on("data", data => { report += data; });
  await new Promise(resolve => footprint.once("close", resolve));
  const memory = report.match(/Footprint: (.+?) \(/)?.[1];
  console.log(`Idle app: physical footprint ${memory ?? "unavailable"}, RSS ${(Number(usage[0]) / 1024).toFixed(1)} MiB, sampled CPU ${usage[1]}%; no aria2 child.`);
} catch (error) {
  console.error(error);
  for (const directory of ["Inbox", "Abandoned", "Transfers"]) {
    const path = join(home, directory);
    if (existsSync(path)) console.error(directory + ":", readdirSync(path));
  }
  console.error("Native states:", records().map(item => ({ name: item.name, state: item.state, message: item.message })));
  console.error("Fixture requests:", calls.slice(-22));
  console.error("Desktop:", appLog.join("").slice(-3000));
  console.error(browserName + ":", browserLog.join("").slice(-3000));
  process.exitCode = 1;
} finally {
  if (cdp && browser.exitCode === null && browser.signalCode === null) {
    const exited = new Promise(resolve => browser.once("exit", resolve));
    await Promise.race([cdp.send("Browser.close").catch(() => {}), sleep(750)]);
    await Promise.race([exited, sleep(2500)]);
  }
  await shutdown(browser);
  await shutdown(desktop);
  const activeLaunch = launchedDesktop ?? (requestedDesktopLaunch && !desktop ? runningDesktop() : null);
  if (activeLaunch && runningDesktop() === activeLaunch) process.kill(activeLaunch, "SIGTERM");
  if (registered) rmSync(hostManifest);
  fixture.closeAllConnections();
  fixture.close();
  proxy.closeAllConnections();
  proxy.close();
  // Chromium helper processes can still flush profile files after the main process exits.
  try {
    rmSync(here, { recursive: true, force: true, maxRetries: 6, retryDelay: 100 });
  } catch (error) {
    if (process.env.GITHUB_ACTIONS !== "true" || error.code !== "ENOTEMPTY") throw error;
    console.warn("A browser helper still has the temporary profile open. The hosted runner will discard it.");
  }
}
