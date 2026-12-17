// A check of /ns/vehicles (ns-vehicles.js): its ETag and 304 Not Modified, with NS faked.
// Run: node relay/test-ns-vehicles.mjs
// Or:  node relay/test-ns-vehicles.mjs https://haltewekker-relay.tsfaw1.workers.dev   (asks the live relay twice)
import assert from "node:assert/strict";
import { nsVehicles, etagOf, matches } from "./ns-vehicles.js";

const LIVE = process.argv[2] || null;
const cors = { "Access-Control-Allow-Origin": "*" };

async function local() {
  const body = '{"payload":{"treinen":[{"treinNummer":9999,"lat":52.0,"lng":5.0}]}}';
  const asked = [];
  let answers = [];
  const fake = async (u, init) => { asked.push({ u, key: init?.headers?.["Ocp-Apim-Subscription-Key"] }); const a = answers.shift(); return new Response(a.body, { status: a.status }); };
  const env = { NS_KEY: "k" };
  const go = (q = "", inm = null, e = env) => nsVehicles(new Request("https://relay.test/ns/vehicles" + q, { headers: inm ? { "If-None-Match": inm } : {} }),
    new URL("https://relay.test/ns/vehicles" + q), e, cors, fake);

  // the ETag: quoted hex, the same for the same text, another for another
  const t = await etagOf(body);
  assert.match(t, /^"[0-9a-f]{32}"$/);
  assert.equal(await etagOf(body), t);
  assert.notEqual(await etagOf(body + " "), t);
  assert.equal(matches(t, t), true);
  assert.equal(matches("W/" + t, t), true);
  assert.equal(matches('"x", ' + t, t), true);
  assert.equal(matches("*", t), true);
  assert.equal(matches('"x"', t), false);
  assert.equal(matches(null, t), false);
  assert.equal(matches("", t), false);

  assert.equal((await go("?x=1")).status, 400);
  assert.equal((await go("", null, {})).status, 501);

  // a first ask: 200 with its ETag
  answers = [{ status: 200, body }];
  let r = await go();
  assert.equal(r.status, 200);
  assert.equal(await r.text(), body);
  assert.equal(r.headers.get("ETag"), t);
  assert.equal(r.headers.get("Cache-Control"), "max-age=20");
  assert.equal(r.headers.get("Access-Control-Allow-Origin"), "*");
  assert.equal(asked.at(-1).key, "k");
  // the same answer again: 304, no body, the same ETag
  answers = [{ status: 200, body }];
  r = await go("", t);
  assert.equal(r.status, 304);
  assert.equal(await r.text(), "");
  assert.equal(r.headers.get("ETag"), t);
  // NS has moved on: 200 with the new text and a new ETag
  const moved = body.replace("52.0", "52.1");
  answers = [{ status: 200, body: moved }];
  r = await go("", t);
  assert.equal(r.status, 200);
  assert.equal(await r.text(), moved);
  assert.notEqual(r.headers.get("ETag"), t);
  // the older path when the first is 404
  answers = [{ status: 404, body: "" }, { status: 200, body }];
  r = await go();
  assert.equal(r.status, 200);
  assert.equal(asked.at(-1).u, "https://gateway.apiportal.ns.nl/virtual-train-api/vehicle");
  // NS failing: passed on as before, no ETag (never a 304)
  answers = [{ status: 500, body: "err" }];
  r = await go("", t);
  assert.equal(r.status, 500);
  assert.equal(r.headers.get("ETag"), null);
  // NS not answering
  const down = (q) => nsVehicles(new Request("https://relay.test/ns/vehicles"), new URL("https://relay.test/ns/vehicles"), env, cors, async () => { throw new Error("x"); });
  assert.equal((await down()).status, 502);
}

async function live(base) {
  const a = await fetch(base + "/ns/vehicles");
  const tag = a.headers.get("ETag");
  console.log("live", a.status, "ETag", tag);
  if (tag) {
    const b = await fetch(base + "/ns/vehicles", { headers: { "If-None-Match": tag } });
    console.log("again with it:", b.status, "(304 only when NS's answer didn't change)");
  }
}

await local();
if (LIVE) await live(LIVE);
console.log("ns-vehicles: all good");
