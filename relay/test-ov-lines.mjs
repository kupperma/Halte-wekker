// A check of /ov/v1/tripupdates (ov-lines.js): OVapi faked with made-up feeds (synthetic ids and times only).
// Run: node relay/test-ov-lines.mjs
// Or:  node relay/test-ov-lines.mjs <a saved tripUpdates.pb>                (also times reading a whole real feed)
// Or:  node relay/test-ov-lines.mjs https://haltewekker-relay.tsfaw1.workers.dev <route>   (asks the live relay)
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { parseLines, indexFeed, filterFeed, OvLinesCore, ovLines, toMidnight, DAY_MAX, RECHECK_MS, KEEP_MS, WAIT_MS, SOURCE, PATH } from "./ov-lines.js";

const ARG = process.argv[2] || null;

// --- a tiny protobuf writer (only what a GTFS-RT FeedMessage needs here)
const te = new TextEncoder();
function vint(n) { const o = []; do { let b = n % 128; n = Math.floor(n / 128); if (n > 0) b |= 0x80; o.push(b); } while (n > 0); return o; }
const cat = (...parts) => { const n = parts.reduce((a, p) => a + p.length, 0); const o = new Uint8Array(n); let i = 0; for (const p of parts) { o.set(p, i); i += p.length; } return o; };
const fld = (f, bytes) => cat(new Uint8Array(vint(f * 8 + 2)), new Uint8Array(vint(bytes.length)), bytes);
const num = (f, v) => new Uint8Array([...vint(f * 8), ...vint(v)]);
const str = (f, s) => fld(f, te.encode(s));

const header = (ts) => fld(1, cat(str(1, "2.0"), num(2, 0), ...(ts ? [num(3, ts)] : []), fld(1000, cat(num(1, 7), num(2, 60)))));
function stu(seq, stop, time) { return fld(2, cat(num(1, seq), fld(2, cat(num(1, 0), num(2, time))), str(4, stop))); }
function entity(id, trip, route, stops, extra = new Uint8Array(0)) {
  const desc = cat(str(1, trip), str(2, "10:00:00"), str(3, "20300101"), num(4, 0), ...(route !== null ? [str(5, route)] : []), num(6, 0),
    fld(1003, str(1, "OP:L1:" + id)));
  return fld(2, cat(str(1, "2030-01-01:OP:" + id), fld(3, cat(fld(1, desc), ...stops)), extra));
}
const TS = 1893492000; // 2030-01-01, made up
function feed(ts = TS, list = null) {
  return cat(header(ts), ...(list || [
    entity("1", "900001", "7001", [stu(1, "500001", TS + 60), stu(2, "500002", TS + 120)]),
    entity("2", "900002", "7002", [stu(1, "500003", TS + 90)]),
    entity("3", "900003", "7001", [stu(4, "500004", TS + 300)]),
    entity("4", "900004", null, [stu(1, "500005", TS + 30)]),                // no route id: in every answer
    fld(2, cat(str(1, "alert-1"), fld(5, str(1, "x")))),                       // no trip update: in no answer
    entity("5", "900005", "7003", [stu(1, "500006", TS + 45)]),
  ]));
}

// --- a reader as the apps read (field by field, `TripUpdates.parse`): trip_id → its stop updates' raw bytes
function read(b) {
  const out = { ts: null, trips: new Map() };
  const walk = (s, e, fn) => { let i = s; while (i < e) { let k = 0, m = 1, c; do { c = b[i++]; k += (c & 127) * m; m *= 128; } while (c >= 128);
    const f = Math.floor(k / 8), w = k % 8; if (w === 0) { let v = 0, mm = 1; do { c = b[i++]; v += (c & 127) * mm; mm *= 128; } while (c >= 128); fn(f, w, v); }
    else if (w === 2) { let l = 0, mm = 1; do { c = b[i++]; l += (c & 127) * mm; mm *= 128; } while (c >= 128); fn(f, w, [i, i + l]); i += l; } else throw new Error("wire " + w); } };
  walk(0, b.length, (f, w, v) => {
    if (f === 1 && w === 2) walk(v[0], v[1], (g, w2, x) => { if (g === 3 && w2 === 0) out.ts = x; });
    if (f === 2 && w === 2) walk(v[0], v[1], (g, w2, x) => {
      if (g !== 3 || w2 !== 2) return;
      let id = null; const stops = [];
      walk(x[0], x[1], (h, w3, y) => {
        if (h === 1 && w3 === 2) walk(y[0], y[1], (k, w4, z) => { if (k === 1 && w4 === 2) id = new TextDecoder().decode(b.subarray(z[0], z[1])); });
        if (h === 2 && w3 === 2) stops.push(Buffer.from(b.subarray(y[0], y[1])).toString("hex"));
      });
      if (id) out.trips.set(id, stops);
    });
  });
  return out;
}

const U = (q) => new URL("https://relay.test" + PATH + q);

function pure() {
  // the ask: 1 to 8 lines, each [A-Za-z0-9._:-]{1,40}, only `lines`
  assert.deepEqual(parseLines(U("?lines=7002,7001")), ["7001", "7002"]);
  assert.deepEqual(parseLines(U("?lines=7001,7001")), ["7001"]);
  assert.deepEqual(parseLines(U("?lines=7001%2C7002")), ["7001", "7002"]);
  assert.deepEqual(parseLines(U("?lines=1,2,3,4,5,6,7,8")), ["1", "2", "3", "4", "5", "6", "7", "8"]);
  assert.equal(parseLines(U("?lines=1,2,3,4,5,6,7,8,9")), null);
  assert.equal(parseLines(U("?lines=")), null);
  assert.equal(parseLines(U("?lines=7001,")), null);
  assert.equal(parseLines(U("?lines=70 01")), null);
  assert.equal(parseLines(U("?lines=7001&trip=900001")), null);
  assert.equal(parseLines(U("?trip=900001")), null);
  assert.equal(parseLines(U("")), null);
  assert.equal(parseLines(U("?lines=" + "a".repeat(41))), null);

  // reading the whole feed
  const b = feed();
  const ix = indexFeed(b);
  assert.equal(ix.timestamp, TS);
  assert.equal(ix.entities, 6);
  assert.deepEqual([...ix.routes.keys()].sort(), ["7001", "7002", "7003"]);
  assert.equal(ix.routes.get("7001").length, 4);
  assert.equal(ix.loose.length, 2);
  assert.equal(indexFeed(feed(0)), null, "a header with no timestamp is not a feed");
  assert.equal(indexFeed(b.subarray(0, b.length - 3)), null, "cut short is not a feed");
  assert.equal(indexFeed(te.encode("<html>busy</html>")), null);
  assert.equal(indexFeed(new Uint8Array(0)), null);
  assert.equal(indexFeed(cat(...[entity("1", "900001", "7001", [])])), null, "no header");

  // an answer: OVapi's header byte for byte, then only those lines' entities (and the loose one) in the feed's order
  const full = read(b);
  const one = filterFeed(b, ix, ["7001"]);
  const r = read(one);
  assert.equal(r.ts, TS);
  assert.deepEqual([...r.trips.keys()], ["900001", "900003", "900004"]);
  for (const [k, v] of r.trips) assert.deepEqual(v, full.trips.get(k), "each trip exactly as in the whole feed");
  assert.deepEqual(Buffer.from(one.subarray(0, ix.header[1])), Buffer.from(b.subarray(0, ix.header[1])));
  const two = read(filterFeed(b, ix, ["7003", "7002"]));
  assert.deepEqual([...two.trips.keys()], ["900002", "900004", "900005"]);
  const none = read(filterFeed(b, ix, ["7999"]));
  assert.deepEqual([...none.trips.keys()], ["900004"]);
  assert.equal(none.ts, TS);
  assert.ok(filterFeed(b, ix, ["7001"]).length < b.length);

  // the day's budget resets at 00:00 UTC
  assert.equal(toMidnight(Date.UTC(2030, 0, 1, 23, 59, 0)), 60);
  assert.equal(toMidnight(Date.UTC(2030, 0, 1, 0, 0, 0)), 86400);
}

async function core() {
  let now = Date.UTC(2030, 0, 1, 10, 0, 0);
  const asked = [];
  let next = () => new Response(feed(), { status: 200, headers: { ETag: 'W/"a1"', "Last-Modified": "Tue, 01 Jan 2030 10:00:00 GMT" } });
  const fake = async (u, init) => { asked.push({ u, h: { ...(init && init.headers) } }); return next(); };
  const c = new OvLinesCore({}, {}, fake, () => now);
  const ask = (q) => c.fetch(new Request("https://do" + PATH + q));

  let r = await ask("?lines=7001");
  assert.equal(r.status, 200);
  assert.equal(r.headers.get("Content-Type"), "application/x-protobuf");
  assert.deepEqual([...read(new Uint8Array(await r.arrayBuffer())).trips.keys()], ["900001", "900003", "900004"]);
  assert.equal(asked.length, 1);
  assert.equal(asked[0].u, SOURCE);
  assert.equal(asked[0].h["User-Agent"].startsWith("Haltewekker-relay/"), true);
  assert.equal(asked[0].h["If-None-Match"], undefined);
  assert.equal(asked[0].h["Accept-Encoding"], undefined, "gzipped from OVapi: the runtime asks for it and unpacks it");
  assert.equal((await ask("?lines=x y")).status, 400);

  // within 15 s: the copy, no new ask
  now += RECHECK_MS - 1;
  assert.equal((await ask("?lines=7002")).status, 200);
  assert.equal(asked.length, 1);
  // 15 s: a conditional ask; 304 keeps the copy as current
  now += 1;
  next = () => new Response(null, { status: 304 });
  assert.equal((await ask("?lines=7002")).status, 200);
  assert.equal(asked.length, 2);
  assert.equal(asked[1].h["If-None-Match"], 'W/"a1"');
  assert.equal(asked[1].h["If-Modified-Since"], "Tue, 01 Jan 2030 10:00:00 GMT");
  // a new feed replaces it
  now += RECHECK_MS;
  next = () => new Response(feed(TS + 60, [entity("9", "900009", "7001", [stu(1, "500009", TS + 99)])]), { status: 200, headers: { ETag: 'W/"a2"' } });
  r = await ask("?lines=7001");
  const nr = read(new Uint8Array(await r.arrayBuffer()));
  assert.equal(nr.ts, TS + 60);
  assert.deepEqual([...nr.trips.keys()], ["900009"]);
  // OVapi failing: the copy while it was confirmed at most 60 s ago, then 502
  next = () => new Response("down", { status: 503 });
  now += KEEP_MS;
  assert.equal((await ask("?lines=7001")).status, 200);
  now += 1;
  assert.equal((await ask("?lines=7001")).status, 502);
  // something that is not a feed is never kept
  next = () => new Response("<html>", { status: 200 });
  assert.equal((await ask("?lines=7001")).status, 502);
  next = () => { throw new Error("offline"); };
  assert.equal((await ask("?lines=7001")).status, 502);

  // asks at the same time share one fetch
  const c2 = new OvLinesCore({}, {}, async (u, i) => { asked.push({ u }); await new Promise((res) => setTimeout(res, 5)); return new Response(feed(), { status: 200 }); }, () => now);
  const n0 = asked.length;
  const all = await Promise.all([1, 2, 3].map(() => c2.fetch(new Request("https://do" + PATH + "?lines=7001"))));
  assert.deepEqual(all.map((x) => x.status), [200, 200, 200]);
  assert.equal(asked.length - n0, 1);

  // the day's budget: DAY_MAX asks, then 429 until midnight UTC; a new day starts again
  const c3 = new OvLinesCore({}, {}, async () => new Response(feed(), { status: 200 }), () => now);
  c3.day = Math.floor(now / 86400000); c3.asks = DAY_MAX - 1;
  assert.equal((await c3.fetch(new Request("https://do" + PATH + "?lines=7001"))).status, 200);
  r = await c3.fetch(new Request("https://do" + PATH + "?lines=7001"));
  assert.equal(r.status, 429);
  assert.equal(r.headers.get("Retry-After"), String(toMidnight(now)));
  now += 86400000;
  assert.equal((await c3.fetch(new Request("https://do" + PATH + "?lines=7001"))).status, 200);
}

// (review fix) a slow OVapi never holds an ask while a current copy is kept: the copy answers after WAIT_MS and the
// check goes on for the next ask; without a current copy the ask waits for the check
async function slow() {
  let now = Date.UTC(2030, 0, 1, 10, 0, 0);
  let fetches = 0;
  let gate = null;
  let body = () => feed();
  const fake = async () => { fetches++; if (gate) await gate.p; return new Response(body(), { status: 200 }); };
  const deferred = () => { let r; const p = new Promise((res) => { r = res; }); return { p, open: r }; };
  const waited = [];
  const kept = [];
  const ctx = { waitUntil: (p) => kept.push(p) };
  const c = new OvLinesCore(ctx, {}, fake, () => now, async (ms) => { waited.push(ms); });
  const ask = async () => { const r = await c.fetch(new Request("https://do" + PATH + "?lines=7001")); return { status: r.status, feed: r.status === 200 ? read(new Uint8Array(await r.arrayBuffer())) : null }; };
  const pending = async (p) => { let done = false; p.then(() => { done = true; }); await new Promise((res) => setTimeout(res, 5)); return !done; };

  // no copy at all: the ask waits for OVapi, however slow
  gate = deferred();
  let a = ask();
  assert.equal(await pending(a), true, "no copy: waits");
  gate.open();
  let r = await a;
  assert.equal(r.status, 200);
  assert.equal(r.feed.ts, TS);
  assert.equal(fetches, 1);
  assert.deepEqual(waited, []);
  assert.equal(kept.length, 1, "the check is kept going (waitUntil)");

  // a current copy (15 s to 60 s since OVapi confirmed it) and a slow OVapi: the copy answers after WAIT_MS
  now += RECHECK_MS;
  gate = deferred();
  body = () => feed(TS + 60, [entity("9", "900009", "7001", [stu(1, "500009", TS + 99)])]);
  r = await ask();
  assert.equal(r.status, 200);
  assert.equal(r.feed.ts, TS, "the copy");
  assert.deepEqual(waited, [WAIT_MS]);
  assert.equal(fetches, 2);
  // a second ask meanwhile shares the same check (no new fetch) and also gets the copy
  r = await ask();
  assert.equal(r.feed.ts, TS);
  assert.equal(fetches, 2);
  // the check comes back: the next ask has the new feed, without asking OVapi again
  gate.open();
  await new Promise((res) => setTimeout(res, 5));
  r = await ask();
  assert.equal(r.feed.ts, TS + 60);
  assert.deepEqual([...r.feed.trips.keys()], ["900009"]);
  assert.equal(fetches, 2);

  // a copy older than KEEP_MS is not current: the ask waits for the check again
  now += KEEP_MS + 1;
  gate = deferred();
  body = () => feed(TS + 120);
  a = ask();
  assert.equal(await pending(a), true, "an old copy: waits");
  gate.open();
  r = await a;
  assert.equal(r.feed.ts, TS + 120);
  gate = null;
}

async function front() {
  const cors = { "Access-Control-Allow-Origin": "*" };
  const calls = [];
  let answer = () => new Response(feed(), { status: 200, headers: { "Content-Type": "application/x-protobuf", "Cache-Control": "no-store" } });
  const env = { OVLINES: { idFromName: (n) => "id:" + n, get: (id) => ({ fetch: async (u) => { calls.push({ id, u }); return answer(); } }) } };
  const kept = new Map();
  const cache = { match: async (k) => kept.get(k) || undefined, put: async (k, v) => { kept.set(k, v); } };
  const go = (q, e = env, method = "GET") => ovLines(new Request("https://relay.test" + PATH + q, { method }), e, U(q), cors, cache);

  assert.equal((await go("?lines=7001", env, "POST")).status, 405);
  assert.equal((await go("?lines=")).status, 400);
  assert.equal((await go("?lines=7001&stop=500001")).status, 400);
  assert.equal(calls.length, 0, "a bad ask never reaches the Durable Object");
  assert.equal((await go("?lines=7001", {})).status, 501);

  let r = await go("?lines=7002,7001,7001");
  assert.equal(r.status, 200);
  assert.equal(r.headers.get("Access-Control-Allow-Origin"), "*");
  assert.equal(r.headers.get("Content-Type"), "application/x-protobuf");
  assert.equal(calls.at(-1).id, "id:feed");
  assert.equal(calls.at(-1).u, "https://do" + PATH + "?lines=7001,7002");
  assert.equal(r.headers.get("Content-Encoding"), null);
  r = await ovLines(new Request("https://relay.test" + PATH + "?lines=7001", { headers: { "Accept-Encoding": "gzip, deflate" } }), env, U("?lines=7001"), cors, cache);
  assert.equal(r.headers.get("Content-Encoding"), "gzip");

  // the day's budget spent: 429, then answered here until midnight without asking the Durable Object
  answer = () => new Response("busy", { status: 429, headers: { "Retry-After": "120" } });
  r = await go("?lines=7001");
  assert.equal(r.status, 429);
  assert.equal(r.headers.get("Retry-After"), "120");
  const n = calls.length;
  answer = () => new Response(feed(), { status: 200 });
  r = await go("?lines=7001");
  assert.equal(r.status, 429);
  assert.equal(calls.length, n);

  // the Durable Object not answering
  kept.clear();
  const broken = { OVLINES: { idFromName: () => "x", get: () => ({ fetch: async () => { throw new Error("gone"); } }) } };
  assert.equal((await go("?lines=7001", broken)).status, 502);
}

async function timeReal(path) {
  const b = new Uint8Array(readFileSync(path));
  for (let k = 0; k < 3; k++) {
    const t = performance.now();
    const ix = indexFeed(b);
    const ms = performance.now() - t;
    assert.ok(ix, "a real feed reads");
    const some = [...ix.routes.keys()].slice(0, 2);
    const out = filterFeed(b, ix, some);
    console.log(`whole feed ${b.length} B, ${ix.entities} entities, ${ix.routes.size} lines, ${ix.loose.length / 2} without a line: read in ${ms.toFixed(1)} ms; two lines ${out.length} B`);
  }
}

async function live(base, route) {
  const r = await fetch(base + PATH + "?lines=" + encodeURIComponent(route));
  console.log("live", r.status, r.headers.get("Content-Type"));
  if (r.status === 200) {
    const b = new Uint8Array(await r.arrayBuffer());
    const x = read(b);
    console.log(`${b.length} B, ${x.trips.size} trips, feed ${Math.round(Date.now() / 1000 - x.ts)} s old`);
  }
}

pure();
await core();
await slow();
await front();
if (ARG && /^https:/.test(ARG)) await live(ARG, process.argv[3] || "0");
else if (ARG) await timeReal(ARG);
console.log("ov-lines: all good");
