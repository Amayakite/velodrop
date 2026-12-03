import { api } from "./api.js";
document.documentElement.lang = api.i18n.getUILanguage();
for (const element of document.querySelectorAll("[data-message]")) {
  element.textContent = api.i18n.getMessage(element.dataset.message);
}

const status = document.querySelector("#status");
const summary = document.querySelector("#summary");
const takeover = document.querySelector("#takeover");
const minimum = document.querySelector("#minimum");
const excluded = document.querySelector("#excluded");
const version = document.querySelector("#version");
const open = document.querySelector("#open");
const site = document.querySelector("#site");
const siteHost = document.querySelector("#site-host");
const siteState = document.querySelector("#site-state");
const siteToggle = document.querySelector("#site-toggle");
const pause = document.querySelector("#pause");

version.textContent = "v" + api.runtime.getManifest().version;
open.addEventListener("click", async () => {
  open.disabled = true;
  await api.runtime.sendMessage({ action: "open" }).catch(() => null);
  window.close();
});

function matches(host, rule) {
  return Boolean(host && rule) && (host === rule || host.endsWith("." + rule));
}

// Mirrors the worker: a browser rule wins over a VeloDrop rule.
function siteMode(host, rules) {
  const listed = (rules.excludedHosts ?? "").split(/[\s,;]+/).map(value => value.trim().toLowerCase().replace(/^\*?\./, ""));
  if (listed.some(rule => matches(host, rule))) return "browser";
  const matching = (rules.siteRules ?? []).filter(rule => matches(host, rule.host));
  if (matching.some(rule => rule.mode === "browser")) return "browser";
  return matching.some(rule => rule.mode === "velodrop") ? "velodrop" : "default";
}

function pausedUntil(rules) {
  return Number.isFinite(rules.pausedUntil) && rules.pausedUntil > Date.now() ? new Date(rules.pausedUntil) : null;
}

async function activeHost() {
  try {
    const [tab] = await api.tabs.query({ active: true, currentWindow: true });
    const url = new URL(tab?.url ?? "");
    return ["http:", "https:"].includes(url.protocol) ? url.hostname.toLowerCase() : null;
  } catch {
    return null;
  }
}

function render(rules, host) {
  const count = (rules.excludedHosts ?? "").split(/[\s,;]+/).filter(Boolean).length;
  const paused = pausedUntil(rules);
  if (paused) {
    const time = paused.toLocaleTimeString(api.i18n.getUILanguage(), { hour: "2-digit", minute: "2-digit" });
    takeover.textContent = api.i18n.getMessage("takeoverPausedUntil", [time]);
  } else {
    takeover.textContent = api.i18n.getMessage(rules.enabled ? "takeoverOn" : "takeoverOff");
  }
  minimum.textContent = api.i18n.getMessage("minimumShort", [String(rules.minimumMiB)]);
  excluded.textContent = api.i18n.getMessage(count ? "excludedShort" : "excludedNone", [String(count)]);
  summary.hidden = false;

  pause.hidden = !rules.enabled;
  pause.textContent = api.i18n.getMessage(paused ? "resumeTakeover" : "pauseTakeover");
  pause.dataset.paused = String(Boolean(paused));

  site.hidden = !host || !rules.enabled;
  if (!host) return;
  const mode = siteMode(host, rules);
  siteHost.textContent = host;
  siteState.textContent = api.i18n.getMessage(mode === "browser" ? "siteInBrowser"
    : mode === "velodrop" ? "siteAlwaysVeloDrop" : "siteFollowsRules");
  siteState.dataset.mode = mode;
  siteToggle.textContent = api.i18n.getMessage(mode === "browser" ? "siteResume" : "siteKeepInBrowser");
  siteToggle.dataset.mode = mode;
}

async function command(message, host) {
  pause.disabled = true;
  siteToggle.disabled = true;
  const reply = await api.runtime.sendMessage(message).catch(() => null);
  pause.disabled = false;
  siteToggle.disabled = false;
  if (reply?.rules) render(reply.rules, host);
}

const reply = await api.runtime.sendMessage({ action: "ping" }).catch(() => null);
const connected = Boolean(reply?.ok);
status.dataset.connected = String(connected);
status.textContent = api.i18n.getMessage(connected ? "connected" : "notConnected");
open.disabled = !connected;

if (connected && reply.rules) {
  const host = await activeHost();
  render(reply.rules, host);
  siteToggle.addEventListener("click", () => {
    const keep = siteToggle.dataset.mode !== "browser";
    void command({ action: "siteRule", host, mode: keep ? "browser" : "default" }, host);
  });
  pause.addEventListener("click", () => {
    const resume = pause.dataset.paused === "true";
    void command({ action: "pauseTakeover", minutes: resume ? 0 : 30 }, host);
  });
}

const { skippedRule } = await api.storage.session?.get("skippedRule").catch(() => ({})) ?? {};
if (skippedRule && Date.now() - skippedRule.at < 15 * 60_000) {
  const message = api.i18n.getMessage(skippedRule.reason);
  const hint = document.querySelector("#skipped-rule");
  hint.textContent = message;
  hint.hidden = !message;
}
