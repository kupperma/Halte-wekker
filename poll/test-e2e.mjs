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

const hostPost = (path, body) => fetch(base + "/api/host/" + path, {
  method: "POST",
  headers: { Authorization: "Bearer " + hostKey, "Content-Type": "application/json" },
  body: JSON.stringify(body),
});
const hostState = async () => (await fetch(base + "/api/host/state", { headers: { Authorization: "Bearer " + hostKey } })).json();
const XSS = "<img src=x onerror=alert(1)>";

section("vote", async (browser) => {
  const { devices } = require("playwright");
  const phone = devices["iPhone 13"];
  const names = Array.from({ length: 12 }, (_, i) => (i === 11 ? XSS : ""));
  const open = async (ctx) => {
    const pg = await ctx.newPage();
    pg.on("dialog", (d) => { pg.dialogSeen = true; d.dismiss(); });
    await pg.goto(base + "/");
    return pg;
  };
  const tap = (pg, n) => pg.locator(".grid .num").nth(n - 1).click();

  // Full flow, names rendered literally, own number blocked.
  await resetContest({ names });
  let ctx = await browser.newContext({ ...phone });
  let pg = await open(ctx);
  await pg.getByText("Which magazine is yours?").waitFor();
  await tap(pg, 4);
  await pg.getByRole("button", { name: "Next: Category 1" }).click();
  const four = pg.locator(".grid .num").nth(3);
  assert.equal(await four.isDisabled(), true);
  assert.ok((await four.innerText()).includes("yours"));
  await tap(pg, 12);
  assert.ok(await pg.getByText("✓ 12 · " + XSS, { exact: true }).isVisible());
  await pg.getByRole("button", { name: "Next: Category 2" }).click();
  await tap(pg, 7);
  await pg.getByRole("button", { name: "Next: Category 3" }).click();
  await tap(pg, 9);
  await pg.getByRole("button", { name: "Check my votes" }).click();
  assert.equal(await pg.locator(".sum").count(), 3);
  assert.ok(await pg.locator(".sum").first().innerText().then((t) => t.includes("Category 1 · 12 " + XSS)));
  await pg.getByRole("button", { name: "Send my votes" }).click();
  await pg.getByText("Your votes are in").waitFor();
  await pg.getByText("1 person voted").waitFor();
  assert.equal((await hostState()).voters, 1);
  assert.ok(!pg.dialogSeen, "an alert fired");

  // Reload shows the Done screen; change a pick.
  await pg.reload();
  await pg.getByText("Your votes are in").waitFor();
  assert.ok(await pg.getByText("12 " + XSS).first().isVisible());
  await pg.getByRole("button", { name: "Change my votes" }).click();
  await pg.getByRole("button", { name: "Next: Category 1" }).click();
  await pg.getByRole("button", { name: "Next: Category 2" }).click();
  await tap(pg, 20);
  await pg.getByRole("button", { name: "Next: Category 3" }).click();
  await pg.getByRole("button", { name: "Check my votes" }).click();
  await pg.getByRole("button", { name: "Send my votes" }).click();
  await pg.getByText("Your votes are in").waitFor();
  let hs = await hostState();
  assert.equal(hs.voters, 1);
  const col2 = hs.results.columns.find((c) => c.title === "Category 2");
  assert.deepEqual(col2.rows.filter((r) => r.votes > 0).map((r) => r.number), [20]);
  assert.ok(!pg.dialogSeen);
  await ctx.close();

  // Double-tap on Send: one ballot.
  await resetContest();
  ctx = await browser.newContext({ ...phone });
  pg = await open(ctx);
  await pg.getByRole("button", { name: "I didn't make one" }).click();
  for (const n of [1, 2, 3]) {
    await pg.getByRole("button", { name: /^(Next|Check)/ }).click();
    await tap(pg, n);
  }
  await pg.getByRole("button", { name: "Check my votes" }).click();
  await pg.getByRole("button", { name: "Send my votes" }).evaluate((b) => { b.click(); b.click(); });
  await pg.getByText("Your votes are in").waitFor();
  assert.equal((await hostState()).voters, 1);
  await ctx.close();

  // askOwn off: no own step, 1 of 4.
  await resetContest({ askOwn: false });
  ctx = await browser.newContext({ ...phone });
  pg = await open(ctx);
  await pg.getByText("1 of 4").waitFor();
  assert.equal(await pg.getByText("Which magazine is yours?").count(), 0);
  await ctx.close();

  // Closed voting.
  await resetContest({ open: false });
  ctx = await browser.newContext({ ...phone });
  pg = await open(ctx);
  await pg.getByText("Voting is closed").waitFor();
  await ctx.close();

  // No working localStorage: voting still works for the visit.
  await resetContest();
  ctx = await browser.newContext({ ...phone });
  await ctx.addInitScript(() => {
    Object.defineProperty(window, "localStorage", { get() { throw new Error("blocked"); } });
  });
  pg = await open(ctx);
  await pg.getByRole("button", { name: "I didn't make one" }).click();
  for (const n of [5, 6, 7]) {
    await pg.getByRole("button", { name: /^(Next|Check)/ }).click();
    await tap(pg, n);
  }
  await pg.getByRole("button", { name: "Check my votes" }).click();
  await pg.getByRole("button", { name: "Send my votes" }).click();
  await pg.getByText("Your votes are in").waitFor();
  assert.equal((await hostState()).voters, 1);
  await ctx.close();

  // Settings changed after a vote: out-of-range picks show a dash, the page still opens.
  await resetContest();
  ctx = await browser.newContext({ ...phone });
  pg = await open(ctx);
  await pg.getByRole("button", { name: "I didn't make one" }).click();
  for (const n of [12, 3, 4]) {
    await pg.getByRole("button", { name: /^(Next|Check)/ }).click();
    await tap(pg, n);
  }
  await pg.getByRole("button", { name: "Check my votes" }).click();
  await pg.getByRole("button", { name: "Send my votes" }).click();
  await pg.getByText("Your votes are in").waitFor();
  await resetContestKeepVotes();
  await pg.reload();
  await pg.getByText("Your votes are in").waitFor();
  assert.ok(await pg.locator(".rowline").first().innerText().then((t) => t.includes("–")));
  await ctx.close();
});

async function resetContestKeepVotes() {
  const res = await hostPost("settings", { title: "Best magazine", categories: ["Category 1", "Category 2", "Category 3"], magazines: 10, names: [], askOwn: true });
  assert.ok(res.ok);
}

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
