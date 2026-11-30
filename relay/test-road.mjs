// A check of /live/v1/road (road.js): locally with Transitous faked (trimmed real answers in test-road/), or against
// the live relay.
// Run: node relay/test-road.mjs
// Or:  node relay/test-road.mjs https://haltewekker-relay.tsfaw1.workers.dev
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { road, pickRoad, slimRoad, decodePolyline, resetRoads } from "./road.js";

const LIVE = process.argv[2] || null;
const cors = { "Access-Control-Allow-Origin": "*" };
const fx = (n) => JSON.parse(readFileSync(new URL("./test-road/" + n, import.meta.url), "utf8"));
const RAIL = fx("plan-tb-bd-rail.json");      // Tilburg -> Breda by train, 1 Dec 2026 from 13:00 UTC
const BUS = fx("plan-tilburg-bus1.json");     // Tilburg Centraal Station -> Kraaivenstraat, bus 1
const TB = [51.560646, 5.083623], BD = [51.595592, 4.7798405];
const at = (s) => Math.floor(Date.parse(s) / 1000);

async function local() {
  // the polyline: Google's, at the precision Transitous says (6 here)
  assert.deepEqual(decodePolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@"), [[38.5, -120.2], [40.7, -120.95], [43.252, -126.453]]);
  const ic = pickRoad(RAIL, "train", TB, BD, at("2026-12-01T13:07:00Z"), "IC");
  assert.ok(ic && ic.length > 20, "the train's track, not two points");
  assert.ok(Math.abs(ic[0][0] - TB[0]) < 0.01 && Math.abs(ic[ic.length - 1][1] - BD[1]) < 0.01);
  // the track bends: points well off the straight line Tilburg–Breda
  const off = Math.max(...ic.map(([la, lo]) => Math.abs(la - (TB[0] + (BD[0] - TB[0]) * (lo - TB[1]) / (BD[1] - TB[1])))));
  assert.ok(off > 0.005, "off the straight line by " + off);
  // the ride nearest the time asked; none an hour off; none from somewhere else; none of another mode
  const sp = pickRoad(RAIL, "train", TB, BD, at("2026-12-01T13:17:00Z"), "");
  assert.ok(sp && sp.length > 20);
  assert.equal(pickRoad(RAIL, "train", TB, BD, at("2026-12-01T15:00:00Z"), ""), null);
  assert.equal(pickRoad(RAIL, "train", [51.44, 5.48], BD, at("2026-12-01T13:07:00Z"), ""), null);
  assert.equal(pickRoad(RAIL, "bus", TB, BD, at("2026-12-01T13:07:00Z"), ""), null);
  assert.equal(pickRoad({}, "train", TB, BD, 0, ""), null);
  // a bus: its streets
  const b0 = BUS.itineraries[0].legs.find((l) => l.mode === "BUS");
  const bus = pickRoad(BUS, "bus", [b0.from.lat, b0.from.lon], [b0.to.lat, b0.to.lon], at(b0.startTime), "1");
  assert.ok(bus && bus.length > 50);
  // simplified to at most 200 points, 5 decimals, the ends kept
  const s = slimRoad(ic);
  const back = decodePolyline(s, 5);
  assert.ok(back.length >= 2 && back.length <= 200);
  assert.deepEqual(back[0], [Math.round(ic[0][0] * 1e5) / 1e5, Math.round(ic[0][1] * 1e5) / 1e5]);
  assert.ok(decodePolyline(slimRoad(bus, 30), 5).length <= 30);
  assert.equal(slimRoad([[1, 1], [1, 1]]), null);

  // the route
  const asked = [];
  let reply = { status: 200, body: JSON.stringify(RAIL) };
  const fake = async (u) => { asked.push(u); return new Response(reply.body, { status: reply.status }); };
  let clock = Date.parse("2026-12-01T12:52:00Z");
  const kept = new Map();
  const cache = { match: async (k) => (kept.has(k) ? new Response(kept.get(k)) : undefined), put: async (k, r) => { kept.set(k, await r.text()); } };
  const go = (p, ip = "1.2.3.4", method = "GET", c = cache) =>
    road(new Request("https://relay.test" + p, { method, headers: { "CF-Connecting-IP": ip } }), new URL("https://relay.test" + p), cors, fake, () => clock, c);
  const q = `/live/v1/road?mode=train&line=IC&from=${TB}&to=${BD}&at=${at("2026-12-01T13:07:00Z")}`;
  assert.equal((await go(q, "1.2.3.4", "POST")).status, 405);
  for (const bad of ["/live/v1/road", "/live/v1/road?mode=car&from=1,1&to=2,2", `/live/v1/road?mode=train&from=${TB}`,
    `/live/v1/road?mode=train&from=91,1&to=${BD}`, `/live/v1/road?mode=train&from=${TB}&to=${BD}&at=soon`, `${q}&x=1`]) {
    assert.equal((await go(bad)).status, 400, bad);
  }
  assert.equal((await go(`/live/v1/road?mode=train&from=${TB}&to=${TB}`)).status, 404, "no ride to the same place");
  assert.equal(asked.length, 0);
  let r = await go(q);
  assert.equal(r.status, 200);
  assert.equal(r.headers.get("Access-Control-Allow-Origin"), "*");
  assert.equal(r.headers.get("Cache-Control"), "max-age=86400");
  const j = await r.json();
  assert.deepEqual(Object.keys(j), ["shape"]);
  assert.equal(j.shape, s);
  assert.equal(asked.length, 1);
  assert.ok(asked[0].startsWith("https://api.transitous.org/api/v5/plan?fromPlace=51.560646,5.083623&toPlace=51.595592,4.7798405&time=2026-12-01T13:05:00Z&maxTransfers=0&transitModes=RAIL"), asked[0]);
  // kept: the same ride at another time asks nothing; a new Worker finds it in the cache
  await go(q.replace(/at=\d+/, "at=" + at("2026-12-01T13:17:00Z")));
  assert.equal(asked.length, 1);
  resetRoads();
  r = await go(q);
  assert.equal((await r.json()).shape, s);
  assert.equal(asked.length, 1);
  // no such ride: 404, kept 10 minutes
  reply = { status: 200, body: JSON.stringify({ itineraries: [] }) };
  const q2 = `/live/v1/road?mode=bus&from=${TB}&to=${BD}&at=${at("2026-12-01T13:07:00Z")}`;
  assert.equal((await go(q2)).status, 404);
  assert.equal((await go(q2)).status, 404);
  assert.equal(asked.length, 2);
  clock += 11 * 60_000;
  await go(q2);
  assert.equal(asked.length, 3);
  // Transitous down: 502, not kept
  reply = { status: 500, body: "oops" };
  const q3 = `/live/v1/road?mode=tram&from=${TB}&to=${BD}`;
  assert.equal((await go(q3)).status, 502);
  assert.equal((await go(q3)).status, 502);
  assert.equal(asked.length, 5);
  const boom = async () => { throw new Error("down"); };
  r = await road(new Request("https://relay.test" + q3), new URL("https://relay.test" + q3), cors, boom, () => clock, null);
  assert.equal(r.status, 502);
  // a bus, with no Cloudflare cache
  resetRoads();
  reply = { status: 200, body: JSON.stringify(BUS) };
  r = await go(`/live/v1/road?mode=bus&line=1&from=${b0.from.lat.toFixed(5)},${b0.from.lon.toFixed(5)}&to=${b0.to.lat.toFixed(5)},${b0.to.lon.toFixed(5)}&at=${at(b0.startTime)}`, "1.2.3.4", "GET", null);
  assert.equal(r.status, 200);
  assert.ok(decodePolyline((await r.json()).shape).length > 10);
  assert.ok(asked[asked.length - 1].includes("transitModes=BUS,COACH"));
  // 30 a minute per network address
  resetRoads();
  clock = Math.ceil(clock / 60_000) * 60_000;
  for (let i = 0; i < 30; i++) assert.notEqual((await go(q2 + "&line=L" + i, "9.9.9.9")).status, 429);
  assert.equal((await go(q2, "9.9.9.9")).status, 429);
  assert.notEqual((await go(q2, "8.8.8.8")).status, 429);

  // wired in the worker
  const w = readFileSync(new URL("./worker.js", import.meta.url), "utf8");
  assert.ok(w.includes('import { road } from "./road.js";') && w.includes("await road(request, url, cors)"));
  console.log("road: ok");
}

async function live(base) {
  const when = Math.floor(Date.now() / 1000) + 3600;
  const r = await fetch(`${base}/live/v1/road?mode=train&line=IC&from=${TB}&to=${BD}&at=${when}`);
  const t = await r.text();
  console.log("/live/v1/road (Tilburg–Breda)", r.status, t.length, "bytes");
  assert.equal(r.status, 200);
  const pts = decodePolyline(JSON.parse(t).shape);
  assert.ok(pts.length > 10, "a real track: " + pts.length + " points");
  assert.equal((await fetch(`${base}/live/v1/road?mode=car`)).status, 400);
  console.log("live: ok");
}

if (LIVE) await live(LIVE.replace(/\/$/, "")); else await local();
