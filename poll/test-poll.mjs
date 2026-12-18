import assert from "node:assert/strict";
import { ContestCore } from "./contest.js";
import { handle } from "./app.js";
import { page, CLIENT } from "./pages/base.js";
import { DEFAULTS, LIMITS, cleanSettings, checkBallot, Tally, rankRows, columns, toCSV } from "./model.js";

let failed = 0;
async function test(name, fn) {
  try {
    await fn();
    console.log("ok   " + name);
  } catch (e) {
    failed++;
    console.log("FAIL " + name + "\n" + (e && e.stack || e));
    process.exitCode = 1;
  }
}

const voter = "a".repeat(22);

// ---- model: settings
test("cleanSettings keeps the defaults (names padded) and is idempotent", () => {
  const once = cleanSettings(DEFAULTS);
  assert.deepEqual({ ...once.settings, names: [] }, DEFAULTS);
  assert.equal(once.settings.names.length, 37);
  assert.deepEqual(cleanSettings(once.settings), once);
  assert.equal(DEFAULTS.magazines, 37);
  assert.equal(DEFAULTS.title, "Best magazine");
  assert.deepEqual(DEFAULTS.categories, ["Category 1", "Category 2", "Category 3"]);
  assert.equal(LIMITS.maxMagazines, 200);
});
test("cleanSettings rejects bad values and names the field", () => {
  assert.deepEqual(cleanSettings({ ...DEFAULTS, magazines: 1 }), { error: "bad_settings", field: "magazines" });
  assert.deepEqual(cleanSettings({ ...DEFAULTS, magazines: 201 }), { error: "bad_settings", field: "magazines" });
  assert.deepEqual(cleanSettings({ ...DEFAULTS, magazines: 2.5 }), { error: "bad_settings", field: "magazines" });
  assert.equal(cleanSettings({ ...DEFAULTS, categories: ["a", "b", "c", "d", "e", "f"] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, categories: [] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, categories: ["x".repeat(41)] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, categories: ["  "] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, title: "x".repeat(81) }).field, "title");
  assert.equal(cleanSettings({ ...DEFAULTS, title: "   " }).field, "title");
  assert.equal(cleanSettings({ ...DEFAULTS, names: ["x".repeat(61)] }).field, "names");
  assert.equal(cleanSettings(null).error, "bad_settings");
});
test("cleanSettings trims strings", () => {
  const r = cleanSettings({ ...DEFAULTS, title: "  Hi  ", categories: [" A ", "B"], names: [" x "] });
  assert.equal(r.settings.title, "Hi");
  assert.deepEqual(r.settings.categories, ["A", "B"]);
  assert.equal(r.settings.names[0], "x");
});
test("cleanSettings cuts and pads names to the magazine count", () => {
  const long = Array.from({ length: 38 }, (_, i) => "n" + i);
  const cut = cleanSettings({ ...DEFAULTS, names: long });
  assert.equal(cut.settings.names.length, 37);
  assert.equal(cut.settings.names[36], "n36");
  const padded = cleanSettings({ ...DEFAULTS, names: ["a", "b"] });
  assert.equal(padded.settings.names.length, 37);
  assert.equal(padded.settings.names[1], "b");
  assert.equal(padded.settings.names[2], "");
  const fromText = cleanSettings({ ...DEFAULTS, names: "a\nb\r\nc" });
  assert.deepEqual(fromText.settings.names.slice(0, 3), ["a", "b", "c"]);
});

// ---- model: ballots
test("checkBallot accepts a valid ballot", () => {
  assert.deepEqual(checkBallot({ voter, own: 4, picks: [1, 2, 3] }, DEFAULTS), { picks: [1, 2, 3] });
});
test("checkBallot rejects bad voter, picks and own", () => {
  assert.equal(checkBallot({ voter: "a".repeat(21), own: 4, picks: [1, 2, 3] }, DEFAULTS).error, "bad_voter");
  assert.equal(checkBallot({ voter, own: 4, picks: [1, 2] }, DEFAULTS).error, "bad_pick");
  for (const bad of [38, 0, 1.5]) {
    assert.equal(checkBallot({ voter, own: 4, picks: [1, 2, bad] }, DEFAULTS).error, "bad_pick");
  }
  assert.equal(checkBallot({ voter, own: 38, picks: [1, 2, 3] }, DEFAULTS).error, "bad_own");
  assert.equal(checkBallot(null, DEFAULTS).error, "bad_request");
});
test("checkBallot refuses voting for your own magazine unless askOwn is off", () => {
  assert.equal(checkBallot({ voter, own: 4, picks: [1, 4, 3] }, DEFAULTS).error, "own_pick");
  assert.deepEqual(checkBallot({ voter, own: 4, picks: [1, 4, 3] }, { ...DEFAULTS, askOwn: false }), { picks: [1, 4, 3] });
  assert.deepEqual(checkBallot({ voter, own: 38, picks: [1, 2, 3] }, { ...DEFAULTS, askOwn: false }), { picks: [1, 2, 3] });
});
test("checkBallot allows 'I didn't make one' (own null)", () => {
  assert.deepEqual(checkBallot({ voter, own: null, picks: [1, 2, 3] }, DEFAULTS), { picks: [1, 2, 3] });
});

// ---- model: ranking and tallies
test("rankRows ranks by votes then number, ties share a rank", () => {
  const rows = rankRows([{ number: 7, votes: 1 }, { number: 30, votes: 5 }, { number: 4, votes: 5 }, { number: 12, votes: 9 }], []);
  assert.deepEqual(rows.map((r) => r.number), [12, 4, 30, 7]);
  assert.deepEqual(rows.map((r) => r.rank), [1, 2, 2, 4]);
  assert.deepEqual(rows.map((r) => r.tie), [false, true, true, false]);
});
test("rankRows attaches names", () => {
  const rows = rankRows([{ number: 2, votes: 1 }, { number: 1, votes: 0 }], ["One", "Two"]);
  assert.equal(rows[0].name, "Two");
  assert.equal(rows[1].name, "One");
});
test("Tally add/remove/clear/count", () => {
  const t = new Tally();
  t.add([1, 2, 3]); t.add([1, 5, 3]);
  assert.equal(t.count(0, 1), 2);
  assert.equal(t.count(1, 2), 1);
  assert.equal(t.count(2, 9), 0);
  t.remove([1, 2, 3]);
  assert.equal(t.count(0, 1), 1);
  assert.equal(t.count(1, 2), 0);
  t.clear();
  assert.equal(t.count(0, 1), 0);
});
function tallyOf(...ballots) { const t = new Tally(); for (const b of ballots) t.add(b); return t; }
test("columns: Overall first, then categories, sums over categories", () => {
  const cols = columns(tallyOf([12, 12, 23], [12, 7, 23]), DEFAULTS, { top: Infinity });
  assert.deepEqual(cols.map((c) => c.key), ["overall", "c0", "c1", "c2"]);
  assert.equal(cols[0].title, "Overall");
  assert.equal(cols[1].title, "Category 1");
  const o = cols[0].rows;
  assert.equal(o[0].number, 12); assert.equal(o[0].votes, 3);
  assert.equal(o[1].number, 23); assert.equal(o[1].votes, 2);
  assert.equal(o[2].number, 7); assert.equal(o[2].votes, 1);
});
test("columns ignore picks outside the current settings", () => {
  const small = { ...DEFAULTS, magazines: 10 };
  const cols = columns(tallyOf([12, 3, 3]), small, { top: Infinity });
  for (const c of cols) assert.ok(!c.rows.some((r) => r.number === 12));
  assert.equal(cols[0].rows.length, 10);
  const two = { ...DEFAULTS, categories: ["A", "B"] };
  const c2 = columns(tallyOf([1, 2, 5], [1, 2, 5]), two, { top: Infinity });
  assert.equal(c2.length, 3);
  assert.equal(c2[0].rows.find((r) => r.number === 5).votes, 0);
  assert.equal(c2[0].rows.find((r) => r.number === 1).votes, 2);
});
test("columns public view: top 5 with votes, empty when none", () => {
  const t = tallyOf([1, 1, 1], [2, 2, 2], [3, 3, 3], [4, 4, 4], [5, 5, 5], [6, 6, 6], [7, 7, 7]);
  const cols = columns(t, DEFAULTS, { top: 5 });
  assert.equal(cols[1].rows.length, 5);
  assert.deepEqual(cols[1].rows.map((r) => r.number), [1, 2, 3, 4, 5]);
  assert.ok(cols[1].rows.every((r) => r.rank === 1 && r.tie)); // all tied on 1 vote
  assert.deepEqual(columns(new Tally(), DEFAULTS, { top: 5 }).map((c) => c.rows), [[], [], [], []]);
});
test("columns full view lists every magazine with zeros", () => {
  const cols = columns(new Tally(), DEFAULTS, { top: Infinity });
  for (const c of cols) assert.equal(c.rows.length, 37);
  assert.equal(cols[1].rows[0].votes, 0);
});

// ---- model: CSV
test("toCSV order, header, ranks, line endings", () => {
  const settings = { ...DEFAULTS, categories: ["A", "B"], magazines: 3 };
  const cols = columns(tallyOf([1, 1], [2, 1], [3, 3]), settings, { top: Infinity });
  const lines = toCSV(cols).split("\r\n");
  assert.equal(lines[0], "category,rank,number,name,votes");
  assert.equal(lines.at(-1), "");
  assert.ok(lines[1].startsWith("A,"));
  assert.ok(lines.findIndex((l) => l.startsWith("Overall,")) > lines.findIndex((l) => l.startsWith("B,")));
  assert.ok(lines.includes("A,=2,2,,1") || lines.includes("A,=1,1,,1"));
  assert.ok(!toCSV(cols).includes("\n\n"));
});
test("toCSV escapes names and neutralises formulas", () => {
  const settings = { ...DEFAULTS, categories: ["A"], magazines: 2, names: ["=SUM(A1)", '"Mag", & Co'] };
  const csv = toCSV(columns(tallyOf([1], [2]), settings, { top: Infinity }));
  assert.ok(csv.includes("'=SUM(A1)"));
  assert.ok(csv.includes('"""Mag"", & Co"'));
  for (const c of ["+", "-", "@"]) {
    const s = { ...settings, names: [c + "x", "y"] };
    assert.ok(toCSV(columns(tallyOf([1]), s, { top: Infinity })).includes("'" + c + "x"));
  }
});

// ---- core
class FakeStorage {
  constructor() { this.map = new Map(); this.alarmAt = null; }
  async get(k) { const v = this.map.get(k); return v === undefined ? undefined : structuredClone(v); }
  async put(k, v) { this.map.set(k, structuredClone(v)); }
  async delete(k) {
    if (Array.isArray(k)) { let n = 0; for (const x of k) if (this.map.delete(x)) n++; return n; }
    return this.map.delete(k);
  }
  async list({ prefix = "", start = "" } = {}) {
    const keys = [...this.map.keys()].filter((k) => k.startsWith(prefix) && k >= start).sort();
    return new Map(keys.map((k) => [k, structuredClone(this.map.get(k))]));
  }
  async getAlarm() { return this.alarmAt; }
  async setAlarm(t) { this.alarmAt = t; }
  async deleteAlarm() { this.alarmAt = null; }
}
class FakeSocket {
  constructor() { this.sent = []; this.closed = null; this.attachment = null; this.throws = false; }
  send(m) {
    if (this.throws) throw new Error("gone");
    let v;
    try { v = JSON.parse(m); } catch { v = m; } // "pong" is plain text
    this.sent.push(v);
  }
  close(code, reason) { this.closed = { code, reason }; }
  serializeAttachment(a) { this.attachment = structuredClone(a); }
  deserializeAttachment() { return this.attachment; }
}
class FakeCtx {
  constructor(storage = new FakeStorage()) { this.storage = storage; this.sockets = []; }
  blockConcurrencyWhile(fn) { return fn(); }
  acceptWebSocket(ws) { this.sockets.push(ws); }
  getWebSockets() { return this.sockets; }
  setWebSocketAutoResponse(pair) { this.autoResponse = pair; }
}
function makeCore(env = { HOST_KEY: "k" }, storage) {
  const clock = { t: 1_000_000 };
  const timers = [];
  const core = new ContestCore(new FakeCtx(storage), env, {
    now: () => clock.t,
    setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    socketPair: () => [{ client: true }, new FakeSocket()],
    upgradeResponse: () => new Response(null, { status: 200 }),
    autoResponse: (request, response) => ({ request, response }),
  });
  const call = async (path, { method, body, headers = {}, raw } = {}) => {
    const init = { method: method || (body === undefined && raw === undefined ? "GET" : "POST"), headers };
    if (body !== undefined || raw !== undefined) init.body = raw !== undefined ? raw : JSON.stringify(body);
    return core.fetch(new Request("https://poll.test" + path, init));
  };
  const host = (path, body) => call(path, { body, headers: { Authorization: "Bearer k" } });
  return { core, clock, call, host, timers, storage: core.ctx.storage };
}
const code = (i) => String(i).padStart(22, "x");
const vote = (call, v, picks = [1, 2, 3], headers = {}) => call("/api/vote", { body: { voter: v, own: null, picks }, headers });
const totals = (state) => state.results.columns.slice(1).map((c) => c.rows.reduce((a, r) => a + r.votes, 0));

test("core: fresh state is the defaults", async () => {
  const { call } = makeCore();
  const r = await call("/api/state");
  assert.equal(r.headers.get("Cache-Control"), "no-store");
  const s = await r.json();
  assert.equal(s.type, "state");
  assert.equal(s.title, DEFAULTS.title);
  assert.deepEqual(s.categories, DEFAULTS.categories);
  assert.equal(s.magazines, 37);
  assert.equal(s.askOwn, true);
  assert.equal(s.open, true);
  assert.equal(s.showResults, true);
  assert.equal(s.voters, 0);
  assert.equal(s.results.columns.length, 4);
  for (const c of s.results.columns) assert.deepEqual(c.rows, []);
});
test("core: a vote is stored and readable back", async () => {
  const { call } = makeCore();
  assert.deepEqual(await (await call("/api/ballot?voter=" + voter)).json(), { picks: null });
  const r = await vote(call, voter, [5, 6, 7]);
  assert.deepEqual(await r.json(), { ok: true, voters: 1 });
  assert.deepEqual(await (await call("/api/ballot?voter=" + voter)).json(), { picks: [5, 6, 7] });
  const s = await (await call("/api/state")).json();
  assert.equal(s.voters, 1);
  assert.equal(s.results.columns[0].rows[0].votes, 1);
});
test("core: a bad vote is a 400 with the reason", async () => {
  const { call } = makeCore();
  const r = await vote(call, voter, [1, 2, 99]);
  assert.equal(r.status, 400);
  assert.deepEqual(await r.json(), { error: "bad_pick" });
  assert.equal((await call("/api/vote", { raw: "not json" })).status, 400);
});
test("core: a re-send replaces the ballot", async () => {
  const { call } = makeCore();
  await vote(call, voter, [1, 2, 3]);
  const r = await vote(call, voter, [4, 5, 6]);
  assert.equal((await r.json()).voters, 1);
  const s = await (await call("/api/state")).json();
  assert.equal(s.voters, 1);
  assert.deepEqual(totals(s), [1, 1, 1]);
  assert.deepEqual(s.results.columns[1].rows.map((x) => x.number), [4]);
});
test("core: two sends at once count once", async () => {
  const { call } = makeCore();
  const [a, b] = await Promise.all([vote(call, voter, [1, 2, 3]), vote(call, voter, [4, 5, 6])]);
  assert.equal(a.status, 200);
  assert.equal(b.status, 200);
  const s = await (await call("/api/state")).json();
  assert.equal(s.voters, 1);
  assert.deepEqual(totals(s), [1, 1, 1]);
});
test("core: closed refuses votes, reopened accepts", async () => {
  const { call, host } = makeCore();
  assert.equal((await host("/api/host/voting", { open: false })).status, 200);
  const r = await vote(call, voter);
  assert.equal(r.status, 409);
  assert.deepEqual(await r.json(), { error: "closed" });
  await host("/api/host/voting", { open: true });
  assert.equal((await vote(call, voter)).status, 200);
});
test("core: hidden results are absent publicly, present for the host", async () => {
  const { call, host } = makeCore();
  await vote(call, voter, [1, 2, 3]);
  await host("/api/host/results", { show: false });
  const text = await (await call("/api/state")).text();
  assert.equal(JSON.parse(text).results, null);
  assert.ok(!text.includes('"votes"'));
  assert.ok(!text.includes('"rows"'));
  const h = await (await call("/api/host/state", { headers: { Authorization: "Bearer k" } })).json();
  assert.equal(h.host, true);
  assert.equal(h.results.columns[0].rows.length, 37);
});
test("core: public results show the top 5, the host everything", async () => {
  const { call, host } = makeCore();
  for (let i = 1; i <= 7; i++) await vote(call, code(i), [i, i, i]);
  const s = await (await call("/api/state")).json();
  for (const c of s.results.columns) assert.equal(c.rows.length, 5);
  const h = await (await call("/api/host/state", { headers: { Authorization: "Bearer k" } })).json();
  for (const c of h.results.columns) assert.equal(c.rows.length, 37);
});
test("core: host routes need the key", async () => {
  const { call } = makeCore();
  assert.equal((await call("/api/host/state")).status, 401);
  assert.equal((await call("/api/host/state", { headers: { Authorization: "Bearer nope" } })).status, 401);
  assert.equal((await call("/api/host/state", { headers: { Authorization: "k" } })).status, 401);
  assert.deepEqual(await (await call("/api/host/state")).json(), { error: "unauthorized" });
  assert.equal((await call("/api/host/state", { headers: { Authorization: "Bearer k" } })).status, 200);
  const none = makeCore({});
  const r = await none.call("/api/host/state", { headers: { Authorization: "Bearer k" } });
  assert.equal(r.status, 503);
  assert.deepEqual(await r.json(), { error: "not_configured" });
});
test("core: host settings are validated and applied", async () => {
  const { call, host } = makeCore();
  const bad = await host("/api/host/settings", { ...DEFAULTS, categories: ["a", "b", "c", "d", "e", "f"] });
  assert.equal(bad.status, 400);
  assert.deepEqual(await bad.json(), { error: "bad_settings", field: "categories" });
  const ok = await host("/api/host/settings", { ...DEFAULTS, title: "Mags", magazines: 5, names: "One\nTwo" });
  const body = await ok.json();
  assert.equal(body.ok, true);
  assert.equal(body.state.title, "Mags");
  assert.equal(body.state.names[1], "Two");
  assert.equal((await (await call("/api/state")).json()).magazines, 5);
});
test("core: settings changed after votes keep working", async () => {
  const { call, host } = makeCore();
  await vote(call, voter, [12, 3, 4]);
  await host("/api/host/settings", { ...DEFAULTS, magazines: 10 });
  const s = await (await call("/api/state")).json();
  assert.equal(s.voters, 1);
  assert.ok(!s.results.columns[1].rows.some((r) => r.number === 12));
  assert.deepEqual((await (await call("/api/ballot?voter=" + voter)).json()).picks, [12, 3, 4]);
  await host("/api/host/settings", { ...DEFAULTS, categories: ["Only"], magazines: 20 });
  assert.equal((await (await call("/api/state")).json()).results.columns.length, 2);
});
test("core: flood guard limits new voter codes per address and hour", async () => {
  const { call, clock } = makeCore();
  const ip = { "CF-Connecting-IP": "1.2.3.4" };
  for (let i = 0; i < 600; i++) assert.equal((await vote(call, code(i), [1, 2, 3], ip)).status, 200, "vote " + i);
  const r = await vote(call, code(600), [1, 2, 3], ip);
  assert.equal(r.status, 429);
  assert.deepEqual(await r.json(), { error: "slow_down" });
  assert.equal((await vote(call, code(5), [4, 5, 6], ip)).status, 200);
  assert.equal((await vote(call, code(601), [1, 2, 3], { "CF-Connecting-IP": "5.6.7.8" })).status, 200);
  clock.t += 3_600_000;
  assert.equal((await vote(call, code(600), [1, 2, 3], ip)).status, 200);
});
test("core: a full house refuses new voters but not known ones", async () => {
  const { core, call } = makeCore();
  for (let i = 0; i < 5000; i++) core.ballots.set(code(i), { picks: [1, 2, 3], at: 1 });
  const r = await vote(call, code(9999));
  assert.equal(r.status, 409);
  assert.deepEqual(await r.json(), { error: "full" });
  assert.equal((await vote(call, code(3), [4, 5, 6])).status, 200);
});
test("core: oversized bodies are 413", async () => {
  const { call, host } = makeCore();
  const big = JSON.stringify({ voter, own: null, picks: [1, 2, 3], pad: "x".repeat(2049) });
  assert.equal((await call("/api/vote", { raw: big })).status, 413);
  const huge = await host("/api/host/settings", { ...DEFAULTS, title: "x".repeat(16384) });
  assert.equal(huge.status, 413);
});
test("core: CSV export", async () => {
  const { call, host } = makeCore();
  await vote(call, voter, [1, 2, 3]);
  const r = await call("/api/host/export.csv", { headers: { Authorization: "Bearer k" } });
  assert.equal(r.headers.get("Content-Type"), "text/csv; charset=utf-8");
  assert.equal(r.headers.get("Content-Disposition"), 'attachment; filename="magazine-vote-results.csv"');
  const text = await r.text();
  assert.ok(text.startsWith("category,rank,number,name,votes\r\n"));
  assert.ok(text.includes("Category 1,1,1,,1"));
  assert.equal((await call("/api/host/export.csv")).status, 401);
});
test("core: clear needs CLEAR and empties the ballots", async () => {
  const { call, host, storage, core } = makeCore();
  await vote(call, voter);
  assert.equal((await host("/api/host/clear", {})).status, 400);
  assert.equal((await host("/api/host/clear", { confirm: "clear" })).status, 400);
  assert.equal((await call("/api/state").then((r) => r.json())).voters, 1);
  assert.equal((await host("/api/host/clear", { confirm: "CLEAR" })).status, 200);
  assert.equal((await (await call("/api/state")).json()).voters, 0);
  assert.ok(![...storage.map.keys()].some((k) => k.startsWith("b:")));
  assert.equal(await storage.getAlarm(), null);
  assert.deepEqual(totals(await (await call("/api/host/state", { headers: { Authorization: "Bearer k" } })).json()), [0, 0, 0]);
});
test("core: the alarm clears ballots after 60 days and keeps settings", async () => {
  const { core, call, host, clock, storage } = makeCore();
  await host("/api/host/settings", { ...DEFAULTS, title: "Kept" });
  await vote(call, voter);
  assert.equal(await storage.getAlarm(), clock.t + 5_184_000_000);
  await core.alarm();
  const s = await (await call("/api/state")).json();
  assert.equal(s.voters, 0);
  assert.equal(s.title, "Kept");
  assert.ok(![...storage.map.keys()].some((k) => k.startsWith("b:")));
});
test("core: a rebuilt core reloads settings and tallies", async () => {
  const a = makeCore();
  await a.host("/api/host/settings", { ...DEFAULTS, title: "Again" });
  await vote(a.call, voter, [1, 2, 3]);
  await vote(a.call, code(2), [1, 5, 6]);
  const b = makeCore({ HOST_KEY: "k" }, a.storage);
  const s = await (await b.call("/api/state")).json();
  assert.equal(s.title, "Again");
  assert.equal(s.voters, 2);
  assert.equal(s.results.columns[0].rows[0].votes, 2);
  assert.deepEqual((await (await b.call("/api/ballot?voter=" + voter)).json()).picks, [1, 2, 3]);
});

// ---- live updates
const connect = async (core) => {
  const res = await core.fetch(new Request("https://poll.test/api/live", { headers: { Upgrade: "websocket" } }));
  assert.ok(res);
  return core.ctx.sockets[core.ctx.sockets.length - 1];
};
test("live: connecting sends one public state", async () => {
  const { core } = makeCore();
  const ws = await connect(core);
  assert.equal(ws.sent.length, 1);
  assert.equal(ws.sent[0].type, "state");
  assert.equal(ws.sent[0].host, undefined);
  assert.deepEqual(ws.attachment, { host: false });
});
test("live: the host handshake needs the right key", async () => {
  const { core } = makeCore();
  const ok = await connect(core);
  await core.webSocketMessage(ok, JSON.stringify({ type: "host", key: "k" }));
  assert.equal(ok.sent[1].host, true);
  assert.deepEqual(ok.attachment, { host: true });
  const bad = await connect(core);
  await core.webSocketMessage(bad, JSON.stringify({ type: "host", key: "nope" }));
  assert.deepEqual(bad.closed, { code: 4001, reason: "unauthorized" });
  const none = makeCore({});
  const ws = await connect(none.core);
  await none.core.webSocketMessage(ws, JSON.stringify({ type: "host", key: "" }));
  assert.equal(ws.closed.code, 4001);
});
test("live: other messages are ignored", async () => {
  const { core } = makeCore();
  const ws = await connect(core);
  await core.webSocketMessage(ws, "not json");
  await core.webSocketMessage(ws, JSON.stringify({ type: "hello" }));
  await core.webSocketMessage(ws, new ArrayBuffer(4));
  assert.equal(ws.sent.length, 1);
  assert.equal(ws.closed, null);
});
test("live: a vote reaches public and host sockets, hidden results stay hidden", async () => {
  const { core, call, host, timers, clock } = makeCore();
  const pub = await connect(core);
  const hst = await connect(core);
  await core.webSocketMessage(hst, JSON.stringify({ type: "host", key: "k" }));
  await vote(call, voter);
  assert.equal(pub.sent.at(-1).voters, 1);
  assert.equal(hst.sent.at(-1).voters, 1);
  assert.equal(hst.sent.at(-1).results.columns[0].rows.length, 37);
  assert.equal(pub.sent.at(-1).results.columns[0].rows.length, 3); // only magazines with votes
  await host("/api/host/results", { show: false });
  clock.t += 1000;
  timers.at(-1).fn(); // the broadcast the settings change scheduled
  assert.equal(pub.sent.at(-1).results, null);
  clock.t += 1000;
  await vote(call, code(2));
  assert.equal(pub.sent.at(-1).results, null);
  assert.ok(hst.sent.at(-1).results);
});
test("live: broadcasts are limited to one per second, with one timer", async () => {
  const { core, call, timers, clock } = makeCore();
  const ws = await connect(core);
  await vote(call, code(1));
  await vote(call, code(2));
  await vote(call, code(3));
  assert.equal(ws.sent.length, 2); // connect + the first vote
  assert.equal(ws.sent.at(-1).voters, 1);
  assert.equal(timers.length, 1);
  assert.equal(timers[0].ms, 1000);
  clock.t += 1000;
  timers[0].fn();
  assert.equal(ws.sent.length, 3);
  assert.equal(ws.sent.at(-1).voters, 3);
  assert.equal(timers.length, 1);
  await vote(call, code(4)); // still inside the gap after the timed broadcast: a new timer
  assert.equal(timers.length, 2);
});
test("live: 'ping' is answered 'pong' by the runtime without waking the object, and by the object if it gets one", async () => {
  const { core } = makeCore();
  assert.deepEqual(core.ctx.autoResponse, { request: "ping", response: "pong" });
  const ws = await connect(core);
  await core.webSocketMessage(ws, "ping");
  assert.equal(ws.sent.at(-1), "pong");
  assert.equal(ws.sent.length, 2);
  assert.equal(ws.closed, null);
});
test("live: a socket that throws does not stop the others", async () => {
  const { core, call } = makeCore();
  const bad = await connect(core);
  const good = await connect(core);
  bad.throws = true;
  await vote(call, voter);
  assert.equal(good.sent.at(-1).voters, 1);
});

// ---- router
function routerEnv() {
  const { core } = makeCore();
  return { HOST_KEY: "k", CONTEST: { idFromName: (n) => n, get: () => ({ fetch: (req) => core.fetch(req) }) } };
}
const route = (path, init) => handle(new Request("https://poll.test" + path, init), routerEnv());
test("router: pages are html with the CSP and security headers", async () => {
  for (const path of ["/", "/screen", "/host"]) {
    const res = await route(path);
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("Content-Type"), "text/html; charset=utf-8");
    assert.equal(res.headers.get("Cache-Control"), "no-cache");
    assert.equal(res.headers.get("X-Content-Type-Options"), "nosniff");
    assert.equal(res.headers.get("Referrer-Policy"), "no-referrer");
    const csp = res.headers.get("Content-Security-Policy");
    assert.match(csp, /default-src 'self'/);
    assert.match(csp, /connect-src 'self'/);
    assert.match(csp, /frame-ancestors 'none'/);
    assert.match(await res.text(), /^<!doctype html>/);
  }
});
test("router: /api/* goes to the contest object, with nosniff", async () => {
  const res = await route("/api/state");
  assert.equal(res.status, 200);
  assert.match(res.headers.get("Content-Type"), /json/);
  assert.equal(res.headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal((await res.json()).type, "state");
  assert.equal((await route("/api/host/state")).status, 401);
});
test("router: unknown paths are 404, including prototype names and wrong methods", async () => {
  assert.equal((await route("/nope")).status, 404);
  assert.equal((await route("/constructor")).status, 404);
  assert.equal((await route("/", { method: "POST", body: "x" })).status, 404);
  assert.equal((await route("/nope")).headers.get("X-Content-Type-Options"), "nosniff");
});
test("router: /qr.svg is an svg of this origin", async () => {
  const res = await route("/qr.svg");
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("Content-Type"), "image/svg+xml");
  const svg = await res.text();
  assert.ok(svg.startsWith("<svg"));
  assert.ok(svg.includes('fill="black"'));
});
test("page(): shell with tokens, both colour schemes, and the client helpers", () => {
  const html = page({ title: "T", body: "<main></main>", script: "var x=1;" });
  assert.match(html, /^<!doctype html>\n<html lang="en">/);
  assert.match(html, /name="color-scheme" content="light dark"/);
  assert.match(html, /theme-color" content="#F1F3F5"/);
  assert.match(html, /theme-color" content="#111417"/);
  assert.match(html, /prefers-color-scheme:dark/);
  assert.match(html, /--accent:#0E7A55/);
  assert.match(html, /<main><\/main>/);
  const script = html.slice(html.indexOf("<script>") + 8, html.lastIndexOf("</script>"));
  new Function(script); // parses
  assert.ok(script.endsWith("var x=1;"));
});
test("CLIENT: store falls back to memory, peopleVoted words, api errors carry status and error", async () => {
  const win = { get localStorage() { throw new Error("blocked"); } };
  const fns = new Function("window", "document", "location", CLIENT + "; return { store, peopleVoted, api };")(win, {}, {});
  fns.store.set("k", "v");
  assert.equal(fns.store.get("k"), "v");
  fns.store.remove("k");
  assert.equal(fns.store.get("k"), null);
  assert.equal(fns.peopleVoted(1), "1 person voted");
  assert.equal(fns.peopleVoted(0), "0 people voted");
  assert.equal(fns.peopleVoted(12), "12 people voted");
  const real = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify({ error: "closed" }), { status: 403 });
  try {
    await fns.api("/x");
    assert.fail("should throw");
  } catch (e) { assert.deepEqual(e, { status: 403, error: "closed" }); }
  globalThis.fetch = async () => { throw new TypeError("offline"); };
  try { await fns.api("/x"); assert.fail("should throw"); } catch (e) { assert.deepEqual(e, { status: 0, error: "network" }); }
  globalThis.fetch = real;
});

// A browser for live(): fake WebSocket, timers and clock.
function liveHarness() {
  const clock = { t: 0 };
  let timers = [], nextId = 1;
  const add = (fn, ms, every) => { const id = nextId++; timers.push({ id, fn, at: clock.t + ms, every }); return id; };
  const drop = (id) => { timers = timers.filter((x) => x.id !== id); };
  const advance = (ms) => {
    const end = clock.t + ms;
    for (;;) {
      timers.sort((a, b) => a.at - b.at || a.id - b.id);
      const t = timers[0];
      if (!t || t.at > end) break;
      clock.t = t.at;
      if (t.every) t.at += t.every; else timers.shift();
      t.fn();
    }
    clock.t = end;
  };
  const sockets = [];
  class FakeWS {
    constructor(url) { this.url = url; this.sent = []; this.readyState = 0; this.closed = false; sockets.push(this); }
    send(m) { this.sent.push(m); }
    close() { this.closed = true; this.readyState = 3; }
    open() { this.readyState = 1; this.onopen(); }
  }
  const env = {
    window: {}, document: {}, location: { protocol: "https:", host: "poll.test" }, WebSocket: FakeWS,
    setTimeout: (fn, ms) => add(fn, ms), clearTimeout: drop, setInterval: (fn, ms) => add(fn, ms, ms), clearInterval: drop,
    Date: { now: () => clock.t }, fetch: () => new Promise(() => {}),
  };
  const { live } = new Function(...Object.keys(env), CLIENT + "; return { live };")(...Object.values(env));
  return { live, advance, sockets, clock };
}
test("CLIENT live: pings a quiet socket every 30 s and replaces one that stays silent for 45 s", () => {
  const { live, advance, sockets } = liveHarness();
  const statuses = [], states = [];
  const h = live({ onState: (s) => states.push(s), onStatus: (s) => statuses.push(s) });
  assert.equal(sockets.length, 1);
  const ws = sockets[0];
  ws.open();
  assert.equal(statuses.at(-1), "live");
  advance(29_999);
  assert.deepEqual(ws.sent, [], "no ping before 30 s of quiet");
  advance(1);
  assert.deepEqual(ws.sent, ["ping"]);
  ws.onmessage({ data: "pong" }); // t = 30 s
  advance(15_000);
  assert.deepEqual(ws.sent, ["ping"], "a pong counts as life");
  ws.onmessage({ data: JSON.stringify({ type: "state", voters: 3 }) }); // t = 45 s: a broadcast counts too
  assert.equal(states.at(-1).voters, 3);
  advance(29_999);
  assert.equal(ws.sent.length, 1);
  advance(1); // t = 75 s: 30 s quiet, ping; nothing comes back
  assert.deepEqual(ws.sent, ["ping", "ping"]);
  advance(14_999);
  assert.equal(ws.closed, false, "not yet: 44.999 s quiet");
  advance(1); // t = 90 s: 45 s quiet -> half-open, replace it
  assert.equal(ws.closed, true);
  assert.equal(statuses.at(-1), "offline");
  advance(1_000);
  assert.equal(sockets.length, 2, "a new socket after the reconnect wait");
  if (ws.onclose) ws.onclose(); // the old socket's late close event does not start a second reconnect
  advance(5_000);
  assert.equal(sockets.length, 2);
  sockets[1].open();
  assert.equal(statuses.at(-1), "live");
  advance(30_000);
  assert.deepEqual(sockets[1].sent, ["ping"]);
  h.close();
  advance(120_000);
  assert.equal(sockets.length, 2, "close() stops the heartbeat and reconnects");
  assert.deepEqual(sockets[1].sent, ["ping"]);
});

if (failed) console.log(failed + " failed");
