// Magazine vote end-to-end tests: node poll/test-e2e.mjs <url> <hostKey>  (Playwright, Chromium)
import { createRequire } from "node:module";
import assert from "node:assert/strict";

const require = createRequire(import.meta.url);
const { chromium } = require("playwright");
const [, , baseArg, hostKey] = process.argv;
if (!baseArg || !hostKey) {
  console.log("usage: node poll/test-e2e.mjs <url> <hostKey>");
  process.exit(2);
}
const base = baseArg.replace(/\/$/, "");
let failed = 0;

// Every section starts from a clean contest: this resets it through the host API.
export async function resetContest(settings = {}) {
  const post = async (path, body) => {
    const res = await fetch(base + "/api/host/" + path, {
      method: "POST",
      headers: { Authorization: "Bearer " + hostKey, "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    assert.ok(res.ok, path + ": " + res.status);
  };
  const { title, categories, magazines, names, askOwn, open, showResults } = settings;
  const DEFAULT = { title: "Best magazine", categories: ["Category 1", "Category 2", "Category 3"], magazines: 37, names: [], askOwn: true };
  await post("clear", { confirm: "CLEAR" });
  await post("settings", { ...DEFAULT, ...Object.fromEntries(Object.entries({ title, categories, magazines, names, askOwn }).filter(([, v]) => v !== undefined)) });
  await post("voting", { open: open !== false });
  await post("results", { show: showResults !== false });
}

const sections = [];
const section = (name, fn) => sections.push({ name, fn });

section("routes", async (browser) => {
  await resetContest();
  for (const path of ["/", "/screen", "/host"]) {
    const ctx = await browser.newContext();
    const pg = await ctx.newPage();
    const errors = [];
    pg.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
    pg.on("pageerror", (e) => errors.push(String(e)));
    const res = await pg.goto(base + path);
    assert.equal(res.status(), 200, path);
    assert.deepEqual(errors, [], "console errors on " + path);
    await ctx.close();
  }
  const res404 = await fetch(base + "/nope");
  assert.equal(res404.status, 404);
  const svg = await (await fetch(base + "/qr.svg")).text();
  assert.ok(svg.startsWith("<svg"));
  let jsQR;
  try { jsQR = require("jsqr"); } catch { /* optional */ }
  if (!jsQR) { console.log("skip: jsqr not installed"); return; }
  const ctx = await browser.newContext();
  const pg = await ctx.newPage();
  await pg.goto(base + "/qr.svg");
  const img = await pg.evaluate(async () => {
    const i = new Image();
    i.src = "/qr.svg";
    await i.decode();
    const c = document.createElement("canvas");
    c.width = c.height = 400;
    const g = c.getContext("2d");
    g.fillStyle = "#fff";
    g.fillRect(0, 0, 400, 400);
    g.drawImage(i, 0, 0, 400, 400);
    return { data: Array.from(g.getImageData(0, 0, 400, 400).data) };
  });
  const code = jsQR(Uint8ClampedArray.from(img.data), 400, 400);
  assert.equal(code && code.data, base + "/");
  await ctx.close();
});

const only = process.env.ONLY;
const browser = await chromium.launch();
for (const { name, fn } of sections) {
  if (only && only !== name) continue;
  try {
    await fn(browser);
    console.log("ok   " + name);
  } catch (e) {
    failed++;
    console.log("FAIL " + name + "\n" + (e && e.stack || e));
  }
}
await browser.close();
if (failed) {
  console.log(failed + " failed");
  process.exit(1);
}
