#!/usr/bin/env node
// Self-test of tools/travel/check-vectors.mjs: a clean copy passes, and each broken copy fails for its reason.
// Usage: node tools/travel/check-vectors.test.mjs   (Node 18+, no dependencies; works in a temp dir, never in the repo)
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "../..");
let failed = 0;

function copyTree() {
  const t = fs.mkdtempSync(path.join(os.tmpdir(), "check-vectors-"));
  fs.cpSync(path.join(root, "docs/travel"), path.join(t, "docs/travel"), { recursive: true });
  fs.cpSync(here, path.join(t, "tools/travel"), { recursive: true });
  // the files the decider, host-grep and reader lists name must exist: empty stand-ins
  const d = JSON.parse(fs.readFileSync(path.join(root, "docs/travel/decider-allow.json"), "utf8"));
  const h = JSON.parse(fs.readFileSync(path.join(root, "docs/travel/host-greps.json"), "utf8"));
  const r = JSON.parse(fs.readFileSync(path.join(root, "docs/travel/legacy-readers.json"), "utf8"));
  for (const f of [...d.sites.map((s) => s.file), ...h.greps.map((g) => g.file), ...r.checks.map((c) => c.file)]) {
    fs.mkdirSync(path.dirname(path.join(t, f)), { recursive: true });
    fs.writeFileSync(path.join(t, f), "");
  }
  return t;
}
const edit = (t, f, fn) => {
  const p = path.join(t, "docs/travel", f);
  const o = fs.existsSync(p) ? JSON.parse(fs.readFileSync(p, "utf8")) : null;
  fs.writeFileSync(p, JSON.stringify(fn(o), null, 1) + "\n");
};
function expect(name, setup, ok, needle, env = {}) {
  const t = copyTree();
  try {
    setup(t);
    const e = { ...process.env };
    delete e.TRAVEL_DENYLIST;
    Object.assign(e, typeof env === "function" ? env(t) : env);
    const r = spawnSync(process.execPath, [path.join(t, "tools/travel/check-vectors.mjs")], { encoding: "utf8", env: e });
    const out = (r.stdout ?? "") + (r.stderr ?? "");
    const pass = ok ? r.status === 0 : r.status === 1 && (!needle || out.includes(needle));
    console.log(`${pass ? "ok  " : "FAIL"} ${name}`);
    if (!pass) { failed++; console.log(out.replace(/^/gm, "     ")); }
  } finally {
    fs.rmSync(t, { recursive: true, force: true });
  }
}
const field = (over) => ({
  about: "field cases", step: "field",
  scenarios: [{ id: "F99-test", step: "s1b", covers: ["known-K15"], regression: [], source: "F99, curated from a field ride (iOS 0.54.23)",
    events: [{ t: 1797000000, clock: true }], expect: [{ t: 1797000000, path: "ride.to.calls", eq: "no" }], ...over }],
});

// a passing field case goes beside the committed ones, which keep the shipped steps' claims (from S1b on, a field
// case keeps a regression id fixed)
const addField = (o, over) => ({ ...o, scenarios: [...o.scenarios, ...field(over).scenarios] });

expect("clean copy passes", () => {}, true);
expect("a canonical case changed", (t) => edit(t, "tc-time-vectors.json", (o) => { o.delay[0].want.delayMin = 1; return o; }), false, "is not canonical case");
expect("a canonical case moved after an added one", (t) => edit(t, "tc-time-vectors.json", (o) => { o.hhmm.unshift({ name: "x", in: {}, want: {} }); return o; }), false, "is not canonical case");
expect("a case without want", (t) => edit(t, "tc-time-vectors.json", (o) => { delete o.label[13 - 1].want; return o; }), false, "no want");
expect("an unknown file", (t) => fs.writeFileSync(path.join(t, "docs/travel/other.json"), "{}\n"), false, "unknown file");
expect("field case: clock time in source", (t) => edit(t, "tc-field-rides.json", () => field({ source: "F99 (11:11, iOS 9.9.9)" })), false, "clock-time-like");
expect("field case: date in source", (t) => edit(t, "tc-field-rides.json", () => field({ source: "F99 2000-01-02" })), false, "date-like");
expect("field case: run number", (t) => edit(t, "tc-field-rides.json", () => field({ source: "F99 bus 999·0001" })), false, "vehicle run number");
expect("field case: install id", (t) => edit(t, "tc-field-rides.json", () => field({ note: "from 0a1b2c3d" })), false, "install-id-like");
expect("field case: a trip id", (t) => edit(t, "tc-field-rides.json", () => field({ events: [{ t: 1797000000, ride: { owner: "123456789" } }] })), false, "long id-like digits");
expect("field case: a real epoch time in a number", (t) => edit(t, "tc-field-rides.json", () => field({
  events: [{ t: 1797000000, ride: { times: [{ at: 1600000600, asOf: 1797000000 }] } }] })), false, "is a real time or id");
expect("field case: an event at a real time", (t) => edit(t, "tc-field-rides.json", () => field({ events: [{ t: 1600000000, clock: true }] })), false, "is a real time or id");
expect("field case: synthetic-day numbers and metres pass", (t) => edit(t, "tc-field-rides.json", (o) => addField(o, {
  events: [{ t: 1797000000, ride: { times: [{ at: 1797000600, scheduled: 1797000540, asOf: 1796999990 }], metres: 43288 } }] })), true);
expect("field file: a date in its about", (t) => edit(t, "tc-field-rides.json", () => ({ ...field({}), about: "rides of 2000-01-02" })), false, "date-like");
expect("unit file: a run number", (t) => edit(t, "tc-time-vectors.json", (o) => { o.hhmm.push({ name: "x", in: {}, want: {}, why: "bus 999·1234" }); return o; }), false, "vehicle run number 999·####");
expect("unit file: a placeholder run passes", (t) => edit(t, "tc-time-vectors.json", (o) => { o.hhmm.push({ name: "x", in: {}, want: {}, why: "bus 999·0001" }); return o; }), true);
expect("canonical copy: a run number", (t) => {
  const p = path.join(t, "tools/travel/canonical/x.json");
  fs.writeFileSync(p, JSON.stringify({ about: "the 999·4321" }) + "\n");
}, false, "tools/travel/canonical/x.json");
const DENIED = ["Q7", "Z9X"].join(""); // built here, so this file itself does not hold it
const denyFile = (t) => { const p = path.join(t, "deny.txt"); fs.writeFileSync(p, `# local only\n${DENIED}\n`); return { TRAVEL_DENYLIST: p }; };
expect("denylist: a listed id in a file fails, unnamed", (t) => edit(t, "legacy-readers.json", (o) => { o.about += " " + DENIED; return o; }), false, "denylisted field id (TRAVEL_DENYLIST entry 1)", denyFile);
expect("denylist: no listed id passes", () => {}, true, undefined, denyFile);
expect("denylist unset: not checked", (t) => edit(t, "legacy-readers.json", (o) => { o.about += " " + DENIED; return o; }), true);
expect("field case: a private place", (t) => edit(t, "tc-field-rides.json", () => field({ events: [{ t: 1797000000, ride: { to: { name: "Somewhere Else" } } }] })), false, "neither a public stop");
expect("field case: a look's place word passes", (t) => edit(t, "tc-field-rides.json", (o) => addField(o, { events: [{ t: 1797000000, look: { place: "wait", candidates: [] } }] })), true);
expect("field case: a look's place is a word, not a stop", (t) => edit(t, "tc-field-rides.json", () => field({ events: [{ t: 1797000000, look: { place: "Somewhere Else" } }] })), false, "neither a public stop");
expect("field case: a place word elsewhere is a place", (t) => edit(t, "tc-field-rides.json", () => field({ events: [{ t: 1797000000, ride: { to: { name: "home" } } }] })), false, "neither a public stop");
expect("field case: user coordinates", (t) => edit(t, "tc-field-rides.json", () => field({ events: [{ t: 1797000000, you: { lat: 51.6, lon: 5.5 } }] })), false, "lat/lon outside a public stop");
expect("field case: public stop and synthetic keys pass", (t) => edit(t, "tc-field-rides.json", (o) => addField(o, {
  events: [{ t: 1797000000, ride: { to: { name: "Eindhoven Centraal", lat: 51.44, lon: 5.48 }, key: "T305b|1797000120" } }] })), true);
expect("field case: not sparse", (t) => edit(t, "tc-field-rides.json", () => field({ modes: ["normal"] })), false, "sparse");
expect("covers an id that is not open", (t) => edit(t, "tc-field-rides.json", () => field({ covers: ["dock-1"] })), false, "not an open id");
expect("claims: an open id dropped", (t) => edit(t, "tc-claims.json", (o) => { o.steps.s1a = o.steps.s1a.filter((x) => x !== "dock-7"); return o; }), false, "open id dock-7");
expect("claims: a bad host test ref", (t) => edit(t, "tc-claims.json", (o) => { o.hostTests["dock-6"].android = "WatchedRideTest/test_x"; return o; }), false, "JUnit name");
expect("claims: current step without its scenarios", (t) => {
  edit(t, "tc-claims.json", (o) => { o.current = "s1a"; return o; });
  fs.rmSync(path.join(t, "docs/travel/tc-scenarios-s1a.json"), { force: true });
}, false, "tc-scenarios-s1a.json does not exist");
expect("scenario file: s1a scenario not sparse", (t) => {
  edit(t, "tc-scenarios-s1a.json", () => ({ about: "x", step: "s1a", scenarios: [{ id: "s1a-x", covers: ["dock-6"], modes: ["normal"], events: [], expect: [] }] }));
}, false, "sparse");
expect("scenario ids unique", (t) => {
  edit(t, "tc-scenarios-s1a.json", () => ({ about: "x", step: "s1a", scenarios: [{ id: "F99-test", covers: [], events: [], expect: [] }] }));
  edit(t, "tc-field-rides.json", () => field({}));
}, false, "id also in");
expect("a0-allow: a line without a user decision", (t) => fs.appendFileSync(path.join(t, "docs/travel/a0-allow.txt"), "s1b LINE ios/App/TripManager.swift + legTo\n"), false, "a0-allow.txt");
expect("a0-allow: a named decision passes", (t) => fs.appendFileSync(path.join(t, "docs/travel/a0-allow.txt"), "s1u U3 LINE ios/App/TripManager.swift + legs\n"), true);
expect("decider: a tag that is not a kind", (t) => edit(t, "decider-allow.json", (o) => { o.sites[0].tags = ["maybe S2a"]; return o; }), false, "tags");

if (failed) { console.log(`check-vectors.test: ${failed} FAILED`); process.exit(1); }
console.log("check-vectors.test: all passed");
