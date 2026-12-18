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
  const open = async (ctx, before) => {
    const pg = await ctx.newPage();
    pg.on("dialog", (d) => { pg.dialogSeen = true; d.dismiss(); });
    pg.sockets = 0;
    pg.on("websocket", () => { pg.sockets++; }); // the spec: phones do not open a WebSocket
    if (before) await before(pg);
    await pg.goto(base + "/");
    return pg;
  };
  const toFront = (pg) => pg.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
  const inView = (loc) => loc.evaluate((e) => { const r = e.getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; });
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
  assert.equal(pg.sockets, 0, "the vote page opened a WebSocket");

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

  // Closed when the phone opens, reopened later: the closed screen checks again on its own (no reload, no socket).
  await resetContest({ open: false });
  ctx = await browser.newContext({ ...phone });
  pg = await open(ctx, (p) => p.clock.install());
  await pg.getByText("Voting is closed").waitFor();
  await hostPost("voting", { open: true });
  await pg.clock.fastForward(30000); // past one 20 s check, short of the 10 s request timeout it starts
  await pg.getByText("Which magazine is yours?").waitFor({ timeout: 3000 });
  assert.equal(await pg.getByText("Voting is closed").count(), 0);
  assert.equal(pg.sockets, 0, "the vote page opened a WebSocket");
  await ctx.close();

  // Closed mid-vote and reopened: the phone keeps its step and its picks.
  await resetContest();
  ctx = await browser.newContext({ ...phone });
  pg = await open(ctx);
  await pg.getByRole("button", { name: "I didn't make one" }).click();
  await pg.getByRole("button", { name: "Next: Category 1" }).click();
  await tap(pg, 5);
  await pg.getByRole("button", { name: "Next: Category 2" }).click();
  await tap(pg, 6);
  await hostPost("voting", { open: false });
  await toFront(pg); // the phone comes back to the foreground and asks again
  await pg.getByText("Voting is closed").waitFor({ timeout: 3000 });
  await hostPost("voting", { open: true });
  await toFront(pg);
  await pg.getByText("3 of 5").waitFor({ timeout: 3000 });
  assert.equal(await pg.locator(".grid .num").nth(5).getAttribute("aria-pressed"), "true", "pick kept");
  await pg.getByRole("button", { name: "Next: Category 3" }).click();
  await tap(pg, 7);
  await pg.getByRole("button", { name: "Check my votes" }).click();
  // Closed while on Check: Send meets 409; after the reopen the Check step returns with the picks.
  await hostPost("voting", { open: false });
  await pg.getByRole("button", { name: "Send my votes" }).click();
  await pg.getByText("Voting is closed").waitFor();
  await hostPost("voting", { open: true });
  await toFront(pg);
  await pg.getByRole("button", { name: "Send my votes" }).waitFor({ timeout: 3000 });
  assert.deepEqual(await pg.locator(".sum").allInnerTexts(), ["Category 1 · 5", "Category 2 · 6", "Category 3 · 7"]);
  await pg.getByRole("button", { name: "Send my votes" }).click();
  await pg.getByText("Your votes are in").waitFor();
  hs = await hostState();
  assert.equal(hs.voters, 1);
  assert.deepEqual(hs.results.columns.slice(1).map((c) => c.rows.find((r) => r.votes > 0).number), [5, 6, 7]);
  assert.equal(pg.sockets, 0, "the vote page opened a WebSocket");
  await ctx.close();

  // A small phone (320x568): every new step opens at the top, with its title and step count in view;
  // a tap inside a step keeps the scroll position.
  await resetContest({ categories: ["Cover", "Layout", "Story"] });
  ctx = await browser.newContext({ viewport: { width: 320, height: 568 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2 });
  pg = await open(ctx);
  await pg.getByRole("button", { name: "I didn't make one" }).click();
  await pg.getByRole("button", { name: "Next: Cover" }).click();
  await tap(pg, 37);
  assert.ok((await pg.evaluate(() => scrollY)) > 0, "a tap inside a step keeps the scroll position");
  await pg.getByRole("button", { name: "Next: Layout" }).click();
  assert.equal(await pg.locator("h2").innerText(), "Layout");
  assert.ok(await inView(pg.locator("h2")), "the Layout title is off-screen after Next");
  assert.ok(await inView(pg.getByText("3 of 5")), "the step count is off-screen after Next");
  await tap(pg, 36);
  await pg.getByRole("button", { name: "‹ Back" }).click();
  assert.equal(await pg.locator("h2").innerText(), "Cover");
  assert.ok(await inView(pg.locator("h2")), "the Cover title is off-screen after Back");
  await pg.getByRole("button", { name: "Next: Layout" }).click();
  await tap(pg, 36);
  await pg.getByRole("button", { name: "Next: Story" }).click();
  assert.ok(await inView(pg.locator("h2")), "the Story title is off-screen after Next");
  await tap(pg, 35);
  await pg.getByRole("button", { name: "Check my votes" }).click();
  assert.ok(await inView(pg.getByText("Check your votes")), "the Check title is off-screen");
  await pg.locator(".sum").nth(1).click();
  assert.equal(await pg.locator("h2").innerText(), "Layout");
  assert.ok(await inView(pg.locator("h2")), "the Layout title is off-screen after a Check row");
  await tap(pg, 34);
  await pg.getByRole("button", { name: "Next: Story" }).click();
  await pg.getByRole("button", { name: "Check my votes" }).click();
  await pg.getByRole("button", { name: "Send my votes" }).click();
  await pg.getByText("Your votes are in").waitFor();
  assert.ok(await inView(pg.getByText("Your votes are in")), "the Done title is off-screen");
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

let voterSeq = 0;
// A ballot sent straight to the API, like another phone would. picks: number per category.
async function castVote(picks) {
  const code = ("T" + Date.now().toString(36) + (voterSeq++) + "A".repeat(22)).slice(0, 22);
  const res = await fetch(base + "/api/vote", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ voter: code, own: null, picks }),
  });
  assert.ok(res.ok, "vote: " + res.status);
}

section("screen", async (browser) => {
  const VIEW = { width: 1920, height: 1080 };
  const names = Array.from({ length: 12 }, (_, i) => (i === 11 ? "<b>bold</b>" : ""));
  const cols = (pg) => pg.locator(".col");
  const overallFirst = (pg) => pg.locator(".col").first().locator(".r").first();

  await resetContest({ names });
  const ctx = await browser.newContext({ viewport: VIEW });
  const pg = await ctx.newPage();
  const errors = [];
  pg.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
  pg.on("pageerror", (e) => errors.push(String(e)));
  pg.on("dialog", (d) => { pg.dialogSeen = true; d.dismiss(); });
  await pg.goto(base + "/screen");
  await cols(pg).first().waitFor();
  assert.equal(await cols(pg).count(), 4);
  assert.equal(await cols(pg).first().locator(".ct").innerText(), "Overall");
  await pg.getByText("Scan to vote").waitFor();
  await pg.getByText("0 people voted").waitFor();

  // Layout: golden split, QR square and large, row text at least 32 px.
  const box = async (sel) => (await pg.locator(sel).first().boundingBox());
  const left = await box(".results"), right = await box(".side");
  assert.ok(Math.abs(left.width / right.width - 1.618) < 0.1, "golden split " + left.width / right.width);
  const qr = await box(".side img");
  assert.ok(Math.abs(qr.width - qr.height) < 2 && qr.width >= 400, "qr size " + qr.width);

  // A vote from another phone shows within 2 s.
  await castVote([12, 12, 4]);
  await pg.getByText("1 person voted").waitFor({ timeout: 2000 });
  const first = overallFirst(pg);
  await first.getByText("#12").waitFor({ timeout: 2000 });
  assert.ok((await first.innerText()).includes("<b>bold</b>"), "name shown literally");
  assert.equal(await pg.locator(".col b").count(), 0, "no element made from a name");
  const fs = await first.locator(".nm").evaluate((e) => parseFloat(getComputedStyle(e).fontSize));
  assert.ok(fs >= 32, "row text " + fs);
  assert.ok((await first.locator(".bar i").evaluate((e) => e.getBoundingClientRect().width)) > 0);

  // Hidden results: no rows, message in every column; shown again: rows return.
  await hostPost("results", { show: false });
  await pg.getByText("Results hidden until the reveal").first().waitFor({ timeout: 2000 });
  assert.equal(await pg.getByText("Results hidden until the reveal").count(), 4);
  assert.equal(await pg.locator(".r").count(), 0);
  assert.ok(await pg.getByText("1 person voted").isVisible(), "count stays live");
  await hostPost("results", { show: true });
  await overallFirst(pg).waitFor({ timeout: 2000 });
  assert.equal(await pg.getByText("Results hidden until the reveal").count(), 0);

  // Closed voting: message replaces Scan to vote, the QR code stays.
  await hostPost("voting", { open: false });
  await pg.getByText("Voting is closed").waitFor({ timeout: 2000 });
  assert.equal(await pg.getByText("Scan to vote").count(), 0);
  assert.ok((await pg.locator(".side img").evaluate((i) => i.naturalWidth)) > 0);
  await hostPost("voting", { open: true });
  await pg.getByText("Scan to vote").waitFor({ timeout: 2000 });

  // Reconnect: drop the connection, vote meanwhile, come back: current count without a reload.
  await pg.evaluate(() => { window.__marker = 1; });
  await ctx.setOffline(true);
  await pg.evaluate(() => { const s = window.pollLive && window.pollLive.socket(); if (s) s.close(); });
  await pg.waitForTimeout(3000);
  await castVote([5, 5, 5]);
  await ctx.setOffline(false);
  await pg.getByText("2 people voted").waitFor({ timeout: 12000 });
  assert.equal(await pg.evaluate(() => window.__marker), 1, "page was not reloaded");

  assert.ok(!pg.dialogSeen, "an alert fired");
  assert.deepEqual(errors.filter((e) => !/Failed to load resource|ERR_INTERNET_DISCONNECTED/.test(e)), []);
  await ctx.close();

  // Heartbeat on the real runtime: "ping" is answered "pong".
  const pong = await new Promise((resolve) => {
    const ws = new WebSocket(base.replace(/^http/, "ws") + "/api/live");
    const timer = setTimeout(() => { ws.close(); resolve(false); }, 5000);
    ws.onopen = () => ws.send("ping");
    ws.onmessage = (e) => { if (e.data === "pong") { clearTimeout(timer); ws.close(); resolve(true); } };
    ws.onerror = () => { clearTimeout(timer); resolve(false); };
  });
  assert.ok(pong, "no pong for a ping");

  // A socket that goes silent (half-open: no close event ever comes) is replaced after 45 s, without a reload.
  const ctx2 = await browser.newContext({ viewport: VIEW });
  const pg2 = await ctx2.newPage();
  let opened = 0;
  pg2.on("websocket", () => { opened++; });
  await pg2.clock.install();
  await pg2.goto(base + "/screen");
  await pg2.locator("#dot.live").waitFor();
  assert.equal(opened, 1);
  await pg2.evaluate(() => { window.__marker = 1; window.pollLive.socket().send = function () {}; }); // pings get lost
  await pg2.clock.runFor(47000);
  for (let i = 0; i < 50 && opened < 2; i++) await new Promise((r) => setTimeout(r, 100));
  assert.equal(opened, 2, "the silent socket was not replaced");
  await pg2.locator("#dot.live").waitFor({ timeout: 3000 });
  await castVote([7, 7, 7]);
  await pg2.getByText("3 people voted").waitFor({ timeout: 3000 });
  assert.equal(await pg2.evaluate(() => window.__marker), 1, "page was not reloaded");
  await ctx2.close();
});

// The projector screen on smaller or scaled screens: no vote count, number or row is cut off, and every row is on screen.
section("screen-fit", async (browser) => {
  const NAMES = ["Vrij Nederland", "Studio Zes", "Pixel & Ink", "De Gids", "Nova", "Kiosk", "Fold", "Grain", "Urban Pulse", "Het Blad", "Zine Zone", "Papier Hier"];
  const names = Array.from({ length: 37 }, (_, i) => NAMES[i % 12] + " " + (i + 1));
  // Every column gets 5 rows with two-digit (Overall: up to three-digit) counts and a tie ("=2").
  const fill = async (cats, plan) => {
    await resetContest({ categories: cats, names });
    for (const [n, number] of plan) for (let i = 0; i < n; i++) await castVote(cats.map(() => number));
  };
  const check = async (vp, label, minFont) => {
    const ctx = await browser.newContext({ viewport: vp });
    const pg = await ctx.newPage();
    await pg.goto(base + "/screen");
    await pg.locator(".col .r").nth(4).waitFor();
    const m = await pg.evaluate(() => {
      const bad = [];
      const H = innerHeight;
      let font = Infinity;
      for (const col of document.querySelectorAll(".col")) {
        const c = col.getBoundingClientRect(), cs = getComputedStyle(col);
        const right = c.right - parseFloat(cs.paddingRight) + 0.5, bottom = Math.min(c.bottom - parseFloat(cs.paddingBottom), H) + 0.5;
        const title = col.querySelector(".ct").textContent;
        const rows = col.querySelectorAll(".r");
        if (rows.length !== 5) bad.push(title + ": " + rows.length + " rows");
        rows.forEach((r, i) => {
          const at = title + " row " + (i + 1) + " (" + r.querySelector(".r1").textContent + ")";
          for (const k of [".rk", ".no", ".vt"]) {
            const e = r.querySelector(k);
            if (e.getBoundingClientRect().right > right) bad.push(at + ": " + k + " outside its column");
            if (e.scrollWidth > e.clientWidth + 0.5) bad.push(at + ": " + k + " cut");
          }
          if (r.getBoundingClientRect().bottom > bottom) bad.push(at + ": below the card or the screen");
          font = Math.min(font, parseFloat(getComputedStyle(r.querySelector(".r1")).fontSize));
        });
      }
      return { bad, font };
    });
    assert.deepEqual(m.bad, [], label + " " + vp.width + "x" + vp.height);
    if (minFont) assert.ok(m.font >= minFont, label + " row text " + m.font + " px at " + vp.width + "x" + vp.height);
    await ctx.close();
  };

  // Three categories (the event): 4:3 projector, a 1366x768 laptop at 125 %, 720p in a window, 1080p.
  await fill(["Cover", "Layout", "Story"], [[34, 37], [10, 12], [10, 4], [5, 20], [3, 8]]);
  await check({ width: 1024, height: 768 }, "3 categories");
  await check({ width: 1093, height: 614 }, "3 categories");
  await check({ width: 1280, height: 600 }, "3 categories");
  await check({ width: 1280, height: 720 }, "3 categories");
  await check({ width: 1920, height: 1080 }, "3 categories", 32);

  // Five categories (six columns) with three-digit Overall counts.
  await fill(["Cover", "Layout", "Story", "Paper", "Photos"], [[21, 37], [4, 12], [4, 4], [2, 20], [1, 8]]);
  await check({ width: 1920, height: 1080 }, "5 categories");
  await check({ width: 1280, height: 800 }, "5 categories");
  await check({ width: 1280, height: 720 }, "5 categories");
  await check({ width: 1024, height: 768 }, "5 categories");
});

section("host", async (browser) => {
  await resetContest({ names: ["Alpha", XSS] });
  const ctx = await browser.newContext({ acceptDownloads: true });
  const pg = await ctx.newPage();
  const errors = [];
  pg.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });
  pg.on("pageerror", (e) => errors.push(String(e)));
  pg.on("dialog", (d) => { pg.dialogSeen = true; d.dismiss(); });
  await pg.goto(base + "/host");

  // Wrong password, then the right one; reload keeps it.
  await pg.getByLabel("Password").fill("nope");
  await pg.getByRole("button", { name: "Open the host page" }).click();
  await pg.getByText("That password is wrong.").waitFor();
  await pg.getByLabel("Password").fill(hostKey);
  await pg.getByRole("button", { name: "Open the host page" }).click();
  await pg.getByRole("button", { name: "Save changes" }).waitFor();
  await pg.reload();
  await pg.getByRole("button", { name: "Save changes" }).waitFor();
  assert.equal(await pg.getByLabel("Password").isVisible(), false);

  // Settings: 31 name lines for 30 magazines.
  await pg.getByLabel("Title").fill("Expo vote");
  await pg.getByLabel("Categories (one per line)").fill("Cover\nLayout\nStory");
  await pg.getByLabel("Number of magazines").fill("30");
  await pg.getByLabel("Magazine names (one per line)").fill(Array.from({ length: 31 }, (_, i) => (i === 1 ? XSS : "Mag " + (i + 1))).join("\n"));
  await pg.getByText("31 names for 30 magazines").waitFor();
  await pg.getByText("the last 1 is ignored").waitFor();
  await pg.getByRole("button", { name: "Save changes" }).click();
  await pg.getByText("Saved").waitFor();
  let st = await (await fetch(base + "/api/state")).json();
  assert.equal(st.title, "Expo vote");
  assert.deepEqual(st.categories, ["Cover", "Layout", "Story"]);
  assert.equal(st.magazines, 30);
  assert.equal(st.names.length, 30);
  assert.equal(st.names[1], XSS);

  // Voting and results toggles flip the flags and the labels.
  await pg.getByRole("button", { name: "Close voting" }).click();
  await pg.getByRole("button", { name: "Open voting" }).waitFor();
  assert.equal((await hostState()).open, false);
  await pg.getByRole("button", { name: "Open voting" }).click();
  await pg.getByRole("button", { name: "Close voting" }).waitFor();
  assert.equal((await hostState()).open, true);
  await pg.getByRole("button", { name: "Hide results on screens" }).click();
  await pg.getByRole("button", { name: "Show results on screens" }).waitFor();
  assert.equal((await hostState()).showResults, false);
  await pg.getByRole("button", { name: "Show results on screens" }).click();
  await pg.getByRole("button", { name: "Hide results on screens" }).waitFor();
  assert.equal((await hostState()).showResults, true);

  // A vote from elsewhere shows in the results table within 2 s, names literally.
  await castVote([2, 2, 2]);
  await pg.getByText("1 person voted").first().waitFor({ timeout: 2000 });
  const firstRow = pg.locator("table.res").first().locator("tbody tr").first();
  await firstRow.getByText(XSS).waitFor({ timeout: 2000 });
  assert.equal(await pg.locator("table.res img").count(), 0);
  assert.ok(await pg.getByText("1 votes are in", { exact: false }).count() === 0);
  await pg.getByText("1 vote is in", { exact: false }).waitFor();
  assert.equal(await pg.locator("table.res").count(), 4);

  // CSV download.
  const [dl] = await Promise.all([pg.waitForEvent("download"), pg.getByRole("button", { name: "Download results (CSV)" }).click()]);
  const path = await dl.path();
  const csv = (await import("node:fs")).readFileSync(path, "utf8");
  assert.ok(csv.startsWith("category,rank,number,name,votes"), csv.slice(0, 60));

  // Links.
  assert.ok(await pg.getByText(base + "/screen", { exact: true }).isVisible());

  // Clear needs CLEAR.
  const clear = pg.getByRole("button", { name: "Clear all votes" });
  assert.equal(await clear.isDisabled(), true);
  await pg.getByLabel("Type CLEAR to delete every vote").fill("clear");
  assert.equal(await clear.isDisabled(), true);
  await pg.getByLabel("Type CLEAR to delete every vote").fill("CLEAR");
  assert.equal(await clear.isDisabled(), false);
  await clear.click();
  await pg.getByText("0 people voted").first().waitFor({ timeout: 3000 });
  assert.equal((await hostState()).voters, 0);

  // Sign out forgets the key.
  await pg.getByRole("button", { name: "Sign out" }).click();
  await pg.getByRole("button", { name: "Open the host page" }).waitFor();
  await pg.reload();
  await pg.getByRole("button", { name: "Open the host page" }).waitFor();

  assert.ok(!pg.dialogSeen, "an alert fired");
  assert.deepEqual(errors.filter((e) => !/401/.test(e)), []);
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
