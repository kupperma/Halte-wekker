#!/usr/bin/env node
// tools/travel/check-vectors.mjs: offline checks of the shared travel files (VECTORS-PLAN 7.2, DECISIONS privacy rule).
// Usage (from anywhere): node tools/travel/check-vectors.mjs [--quiet]
// Node 18+, no dependencies. Exits 1 with one line per problem.
//
// Checks:
// - every docs/travel/*.json parses and has its envelope (unit vectors, scenarios, claims, decider, host greps, readers);
// - unit case names are unique per section, scenario ids unique across files;
// - the canonical cases are unchanged (tools/travel/canonical, sha256 pinned below) and come first in their sections;
// - tc-claims.json: every open id is claimed, deferred or report-only; covers ids are open ids, regression ids are the
//   other 28 (tools/travel/issue-ids.json); host test refs are well formed; every step up to `current` has a scenario
//   covering each claimed id and a case for each regression id;
// - scenario modes: S1a, S2a and S6b scenarios and every field case run sparse; from S5 every file has a relaunch one;
// - field cases (tc-field-rides.json, and any scenario whose source says field): no date-like or HH:MM-like string
//   anywhere (source included, and the field file's own about), no install-id-like or long id-like digit strings, no
//   number of 1e9 or more outside the synthetic day (1797000000 ± 100000) under any key, no vehicle run numbers
//   (line·NNNN), place names only from the public list below or neutral ("Stop A"), lat/lon only on a public stop;
// - every docs/travel/*.json and tools/travel/canonical/*.json: a vehicle run number (line·NNNN) only as a placeholder
//   line·000N (DECISIONS: no real runs in committed files);
// - with TRAVEL_DENYLIST=<file> (a local list built from the field log, one id per line, never committed): no file under
//   docs/travel or tools/travel holds one of its ids (the id is never printed).
// - a0-allow.txt lines are "<step> <U1|U3|U7|U9|U10> LINE|COUNT …".
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "../..");
const docs = path.join(root, "docs/travel");
const quiet = process.argv.includes("--quiet");
const problems = [];
const bad = (where, what) => problems.push(`${where}: ${what}`);

// VECTORS-PLAN 9: the canonical bytes.
const CANONICAL = {
  "tc-time-vectors.json": "92ec544d0eb4aa537a4ab999cc81ccf555bee8cb9fb25efed19b9c52d0da6c1b",
  "tc-watch-vectors.json": "e259c1ac17e06f8bfa469991468b109c5d507c7cc4086033d41267b0d3774ee0",
  "tc-ride-vectors.json": "a440e70169bbf2bce81dcc7c0bf4000cae3d4eb498809709f4bf98302cb68713",
};
// VECTORS-PLAN 2: public stops that may appear in field cases (extend only with a public station, and say why).
const PUBLIC_PLACES = new Set(["Breda", "Tilburg", "'s-Hertogenbosch", "’s-Hertogenbosch", "Den Bosch", "Eindhoven", "Eindhoven Centraal",
  "Oss", "Nijmegen", "Zwolle", "Antwerpen-Centraal", "Antwerpen", "Roosendaal"]);
const NEUTRAL_PLACE = /^(Stop|Hub|Station|Place|Halte) [A-Z0-9]{1,3}$/;
const RIDE_NAME = /^(?:(?:bus|tram|metro|ferry|replacementBus) [A-Za-z]?[0-9]{1,4}|Intercity|Sprinter|train|bus)$/;
const PLACE_KEYS = new Set(["name", "short", "spoken", "planned", "headsign", "stop", "stopName", "destName", "dest", "place", "from", "to", "via"]);
// S2a: a look's `place` is where the matcher looked (SPEC 4.6), never a stop name.
const LOOK_PLACES = new Set(["board", "confirm", "detect", "home", "wait", "region", "line", "nextLeg"]);
const MODES = new Set(["normal", "sparse", "relaunch"]);
const HOST_REF = /^[A-Z][A-Za-z]+Tests?\/[a-z_][A-Za-z0-9_]*$/;

// DECISIONS: committed field cases hold no real dates, clock times, install ids, run numbers or user coordinates.
const DATE = [/\b\d{4}-\d{1,2}-\d{1,2}\b/, /\b\d{1,2}[\/-]\d{1,2}[\/-]\d{2,4}\b/, /\b\d{1,2}\.\d{1,2}\.\d{4}\b/,
  /\b\d{1,2}\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b/i, /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2}\b/i,
  /\b(januari|februari|maart|april|mei|juni|juli|augustus|september|oktober|november|december)\b/i, /\b20\d{2}\b/];
const CLOCK = /\b\d{1,2}[:h]\d{2}\b/;
const INSTALL = /\b(?=[0-9a-f]*[a-f])(?=[0-9a-f]*[0-9])[0-9a-f]{8}\b/i;
const RUN = /[·•]\s?\d{3,}/;
const RUN_ANY = /([A-Za-z0-9]+)·(\d{3,})/g;
const PLACEHOLDER_RUN = /^000\d$/;
const SYN_LO = 1796900000, SYN_HI = 1797100000;

const read = (p) => fs.readFileSync(p, "utf8");
const sha = (p) => crypto.createHash("sha256").update(fs.readFileSync(p)).digest("hex");
const isObj = (x) => x !== null && typeof x === "object" && !Array.isArray(x);
const deepEq = (a, b) => JSON.stringify(canon(a)) === JSON.stringify(canon(b));
function canon(x) {
  if (Array.isArray(x)) return x.map(canon);
  if (isObj(x)) return Object.fromEntries(Object.keys(x).sort().map((k) => [k, canon(x[k])]));
  return x;
}
function parse(p) {
  try { return JSON.parse(read(p)); } catch (e) { bad(path.relative(root, p), `does not parse: ${e.message}`); return null; }
}

// ------------------------------------------------------------------ load
if (!fs.existsSync(docs)) { console.log("check-vectors: no docs/travel"); process.exit(1); }
const files = fs.readdirSync(docs).filter((f) => f.endsWith(".json")).sort();
const J = Object.fromEntries(files.map((f) => [f, parse(path.join(docs, f))]));
const ids = parse(path.join(here, "issue-ids.json")) ?? { open: [], other: [] };
const OPEN = new Set(ids.open), OTHER = new Set(ids.other);
if (OPEN.size !== 113) bad("tools/travel/issue-ids.json", `${OPEN.size} open ids, want 113`);
if (OTHER.size !== 28) bad("tools/travel/issue-ids.json", `${OTHER.size} other ids, want 28`);

const claims = J["tc-claims.json"];
const order = Array.isArray(claims?.order) ? claims.order : [];
const current = claims?.current;
const known = (s) => s === "d1" || order.includes(s);
const shipped = (s) => order.includes(s) && order.indexOf(s) <= order.indexOf(current);

// ------------------------------------------------------------------ envelopes
let nCases = 0, nScen = 0;
const scenarioIds = new Map();      // id -> file
const covers = new Map();           // id -> Set(step file)
const keeps = new Set();
const scenarioFiles = [];

function envelope(f, o) {
  if (!isObj(o)) { bad(f, "not an object"); return false; }
  if (typeof o.about !== "string" || !o.about) bad(f, "no about");
  // scenario files: {about, step, scenarios} (VECTORS-PLAN 4.1); every other file also has a version
  if (!/^tc-scenarios-|^tc-field-rides\.json$/.test(f) && !Number.isInteger(o.version)) bad(f, "no version");
  return true;
}

for (const f of files) {
  const o = J[f];
  if (o == null) continue;
  if (!envelope(f, o)) continue;
  if (/^tc-.*-vectors\.json$/.test(f)) unitFile(f, o);
  else if (/^tc-scenarios-[a-z0-9]+\.json$/.test(f) || f === "tc-field-rides.json") scenarioFile(f, o);
  else if (f === "tc-claims.json") claimsFile(f, o);
  else if (f === "decider-allow.json") deciderFile(f, o);
  else if (f === "host-greps.json") hostGrepFile(f, o);
  else if (f === "legacy-readers.json") readersFile(f, o);
  else bad(f, "unknown file in docs/travel (add its schema to check-vectors.mjs)");
}

function unitFile(f, o) {
  if (!("spec" in o)) bad(f, "no spec");
  const sections = Object.keys(o).filter((k) => Array.isArray(o[k]));
  if (sections.length === 0) bad(f, "no sections");
  for (const s of sections) {
    const names = new Set();
    for (const [i, c] of o[s].entries()) {
      nCases++;
      if (!isObj(c) || typeof c.name !== "string" || !c.name) { bad(f, `${s}[${i}] has no name`); continue; }
      if (names.has(c.name)) bad(f, `${s}: case name "${c.name}" twice`);
      names.add(c.name);
      if (!("want" in c)) bad(f, `${s}/${c.name}: no want`);
      if (!("in" in c) && !("frame" in c)) bad(f, `${s}/${c.name}: no in (or frame)`);
    }
  }
  const cp = path.join(here, "canonical", f);
  if (CANONICAL[f] && fs.existsSync(cp)) {
    if (sha(cp) !== CANONICAL[f]) bad(`tools/travel/canonical/${f}`, "is not the canonical file (sha256 differs from VECTORS-PLAN 9)");
    const c = parse(cp);
    for (const s of Object.keys(c ?? {}).filter((k) => Array.isArray(c[k]))) {
      const mine = o[s] ?? [];
      c[s].forEach((want, i) => {
        if (!deepEq(mine[i], want)) bad(f, `${s}[${i}] is not canonical case "${want.name}" (canonical cases stay first and unchanged)`);
      });
    }
    for (const k of ["about", "spec", "version"]) if (!deepEq(o[k], c?.[k])) bad(f, `${k} differs from the canonical file`);
  } else if (CANONICAL[f]) bad(f, `no canonical copy at tools/travel/canonical/${f}`);
}

function scenarioFile(f, o) {
  const field = f === "tc-field-rides.json";
  const step = field ? null : f.replace(/^tc-scenarios-|\.json$/g, "");
  if (!field && o.step !== step) bad(f, `step "${o.step}", want "${step}"`);
  if (!Array.isArray(o.scenarios)) { bad(f, "no scenarios"); return; }
  scenarioFiles.push(f);
  if (field) privacy(f, Object.fromEntries(Object.entries(o).filter(([k]) => k !== "scenarios")));
  let relaunch = false;
  for (const [i, sc] of o.scenarios.entries()) {
    nScen++;
    const where = `${f}/${sc?.id ?? `[${i}]`}`;
    if (!isObj(sc) || typeof sc.id !== "string" || !sc.id) { bad(f, `scenario ${i} has no id`); continue; }
    if (scenarioIds.has(sc.id)) bad(where, `id also in ${scenarioIds.get(sc.id)}`);
    scenarioIds.set(sc.id, f);
    const scStep = field ? sc.step : step;
    if (field && !known(scStep ?? "")) bad(where, `field case needs a known step, has "${sc.step}"`);
    for (const k of ["covers", "events", "expect"]) if (!Array.isArray(sc[k])) bad(where, `no ${k} list`);
    for (const id of sc.covers ?? []) {
      if (!OPEN.has(id)) bad(where, `covers "${id}", not an open id`);
      if (!covers.has(id)) covers.set(id, new Set());
      covers.get(id).add(scStep);
    }
    for (const id of sc.regression ?? []) {
      if (!OTHER.has(id) && id !== "INV-10") bad(where, `regression "${id}" is not one of the 28 (SPEC 9b)`);
      keeps.add(id);
    }
    const modes = sc.modes ?? ["normal", "sparse"];
    for (const m of modes) if (!MODES.has(m)) bad(where, `unknown mode ${m}`);
    if (modes.includes("relaunch")) {
      relaunch = true;
      if (typeof sc.relaunchAfter !== "number") bad(where, "relaunch mode needs relaunchAfter");
    }
    if ((field || ["s1a", "s2a", "s6b"].includes(scStep)) && !modes.includes("sparse")) bad(where, "must also run in sparse mode (VECTORS-PLAN 4.3)");
    let last = -Infinity;
    for (const [k, e] of (sc.events ?? []).entries()) {
      if (!isObj(e) || typeof e.t !== "number") { bad(where, `event ${k} has no t`); continue; }
      if (e.t < last) bad(where, `event ${k} goes back in time`);
      last = e.t;
    }
    for (const [k, x] of (sc.expect ?? []).entries()) {
      if (!isObj(x) || typeof x.path !== "string") bad(where, `expect ${k} has no path`);
      else if (typeof x.t !== "number" && !Array.isArray(x.within)) bad(where, `expect ${k} has neither t nor within`);
    }
    if (field || /field/i.test(String(sc.source ?? ""))) privacy(where, sc);
  }
  if (!field && order.indexOf(step) >= order.indexOf("s5") && order.includes(step) && !relaunch) bad(f, "has no relaunch scenario (VECTORS-PLAN 4.3)");
}

// DECISIONS: no real dates, clock times, install ids, run numbers, Home/School names or user coordinates in field cases.
function privacy(where, sc) {
  const walk = (x, key, trail) => {
    if (typeof x === "string") {
      const at = `${where} ${trail}`;
      for (const rx of DATE) if (rx.test(x)) bad(at, `date-like text "${x}" (no real dates in field cases)`);
      if (CLOCK.test(x)) bad(at, `clock-time-like text "${x}" (no times of day in field cases)`);
      if (INSTALL.test(x)) bad(at, `install-id-like text "${x}"`);
      if (RUN.test(x)) bad(at, `vehicle run number in "${x}" (use placeholders like T305a)`);
      for (const m of x.match(/\d{9,}/g) ?? []) {
        const n = Number(m);
        if (!(n >= SYN_LO && n <= SYN_HI)) bad(at, `long id-like digits ${m} (only the synthetic day 1797000000 ± a day may appear)`);
      }
      const lookPlace = key === "place" && /(^|\.)look\.place$/.test(trail) && LOOK_PLACES.has(x);
      // (S3b) a ride's name in frame.change rows ("bus 1", "Intercity") is not a place
      const rideName = key === "name" && RIDE_NAME.test(x);
      if (PLACE_KEYS.has(key) && !lookPlace && !rideName && !PUBLIC_PLACES.has(x) && !NEUTRAL_PLACE.test(x) && !/^[A-Z]?[0-9]+$/.test(x) && !/^T[-A-Za-z0-9]+$/.test(x)) {
        bad(at, `place "${x}" is neither a public stop nor neutral (VECTORS-PLAN 2)`);
      }
      return;
    }
    if (typeof x === "number") {
      if (key !== "lat" && key !== "lon" && x >= 1e9 && !(x >= SYN_LO && x <= SYN_HI)) {
        bad(`${where} ${trail}`, `number ${x} is a real time or id (field times are 1797000000 + seconds since the first event)`);
      }
      return;
    }
    if (Array.isArray(x)) { x.forEach((y, i) => walk(y, key, `${trail}[${i}]`)); return; }
    if (isObj(x)) {
      if ("lat" in x || "lon" in x) {
        if (!PUBLIC_PLACES.has(x.name)) bad(`${where} ${trail}`, "lat/lon outside a public stop (no user coordinates)");
      }
      for (const [k, v] of Object.entries(x)) {
        for (const rx of [...DATE, CLOCK]) if (rx.test(k)) bad(`${where} ${trail}`, `date or time in a key "${k}"`);
        walk(v, k, trail ? `${trail}.${k}` : k);
      }
    }
  };
  walk(sc, "", "");
}

function claimsFile(f, o) {
  if (o.version !== 2) bad(f, "version is not 2");
  if (!order.length || !order.includes(current)) bad(f, "order/current missing or current not in order");
  const all = new Set();
  for (const [s, list] of Object.entries(o.steps ?? {})) {
    if (!order.includes(s)) bad(f, `steps: unknown step ${s}`);
    for (const id of list) { if (!OPEN.has(id)) bad(f, `steps.${s}: ${id} is not an open id`); all.add(id); }
  }
  for (const [d, list] of Object.entries(o.deferred ?? {})) for (const id of list) {
    if (!/^D[0-9]$/.test(d)) bad(f, `deferred: ${d}`);
    if (!OPEN.has(id)) bad(f, `deferred.${d}: ${id} is not an open id`);
    all.add(id);
  }
  for (const id of o.report ?? []) { if (!OPEN.has(id)) bad(f, `report: ${id} is not an open id`); all.add(id); }
  for (const id of OPEN) if (!all.has(id)) bad(f, `open id ${id} is not claimed, deferred or report-only`);
  const reg = new Set();
  for (const [s, list] of Object.entries(o.regression ?? {})) {
    if (!order.includes(s)) bad(f, `regression: unknown step ${s}`);
    for (const id of list) { if (!OTHER.has(id)) bad(f, `regression.${s}: ${id} is not one of the 28`); reg.add(id); }
  }
  for (const list of Object.values(o.regressionNone ?? {})) for (const id of list) { if (!OTHER.has(id)) bad(f, `regressionNone: ${id}`); reg.add(id); }
  for (const id of OTHER) if (!reg.has(id)) bad(f, `SPEC 9b id ${id} has no regression step`);
  for (const [id, refs] of Object.entries(o.hostTests ?? {})) {
    if (!OPEN.has(id) && !OTHER.has(id)) bad(f, `hostTests: unknown id ${id}`);
    for (const [plat, ref] of Object.entries(refs)) {
      if (!HOST_REF.test(ref)) bad(f, `hostTests.${id}.${plat}: "${ref}" is not Class/method`);
      if (plat === "ios" && !/Tests\/test_/.test(ref)) bad(f, `hostTests.${id}.ios: "${ref}" is not an XCTest name (…Tests/test_…)`);
      else if (plat === "android" && (/\/test_/.test(ref) || !/Test\//.test(ref))) bad(f, `hostTests.${id}.android: "${ref}" is not a JUnit name (…Test/name)`);
      else if (plat !== "ios" && plat !== "android") bad(f, `hostTests.${id}: platform ${plat}`);
    }
  }
}

function deciderFile(f, o) {
  if (!isObj(o.patterns) || !Array.isArray(o.patterns.ios) || !Array.isArray(o.patterns.android)) bad(f, "patterns.ios/android missing");
  const seen = new Set();
  for (const s of o.sites ?? []) {
    const where = `${f} ${s.file} ${s.pattern}`;
    try { new RegExp(s.pattern); } catch { bad(where, "pattern does not compile"); }
    if (seen.has(`${s.file}\n${s.pattern}`)) bad(where, "listed twice");
    seen.add(`${s.file}\n${s.pattern}`);
    const plat = String(s.file).split("/")[0];
    if (!(o.patterns?.[plat] ?? []).includes(s.pattern)) bad(where, `pattern not in patterns.${plat}`);
    if (!fs.existsSync(path.join(root, s.file))) bad(where, "file does not exist");
    if (!Number.isInteger(s.count) || s.count < 0) bad(where, "count");
    if (!known(s.step)) bad(where, `unknown step ${s.step}`);
    if (!Array.isArray(s.tags) || !s.tags.length || !s.tags.every((t) => /^(D1|(effect|look|hand|edit|setVehicle) S[0-9][a-z]?)$/.test(t))) bad(where, "tags");
  }
}

function hostGrepFile(f, o) {
  if (!Array.isArray(o.greps)) { bad(f, "no greps"); return; }
  const seen = new Set();
  for (const g of o.greps) {
    const plat = String(g.file).split("/")[0];
    const where = `${f} ${g.method}`;
    if (plat !== "ios" && plat !== "android") bad(where, "file must start with ios/ or android/");
    if (!/^[a-z][A-Za-z0-9]*$/.test(g.method ?? "")) bad(where, "method (lowerCamel, no test_ prefix)");
    if (seen.has(`${plat}/${g.method}`)) bad(where, "method twice on one platform");
    seen.add(`${plat}/${g.method}`);
    if (!fs.existsSync(path.join(root, g.file))) bad(where, "file does not exist");
    const rules = [...(g.mustContain ?? []), ...(g.mustNotContain ?? [])];
    if (!rules.length) bad(where, "no rules");
    for (const r of rules) { try { new RegExp(r); } catch { bad(where, `regex ${r} does not compile`); } }
    if (g.within != null) { try { new RegExp(g.within); } catch { bad(where, "within does not compile"); } }
  }
}

function readersFile(f, o) {
  if (!Array.isArray(o.checks)) { bad(f, "no checks"); return; }
  for (const c of o.checks) {
    const where = `${f} ${c.step} ${c.platform} ${c.file}`;
    if (!known(c.step)) bad(where, "unknown step");
    if (c.platform !== "ios" && c.platform !== "android") bad(where, "platform");
    if (!String(c.file).startsWith(`${c.platform}/`)) bad(where, "file is not under its platform folder");
    if (!fs.existsSync(path.join(root, c.file))) bad(where, "file does not exist");
    if (!Array.isArray(c.forbidden) || !c.forbidden.length) bad(where, "no forbidden names");
  }
}

// ------------------------------------------------------------------ run numbers in every committed travel file
function strings(x, fn, trail = "") {
  if (typeof x === "string") fn(x, trail);
  else if (Array.isArray(x)) x.forEach((y, i) => strings(y, fn, `${trail}[${i}]`));
  else if (isObj(x)) for (const [k, v] of Object.entries(x)) { fn(k, trail); strings(v, fn, trail ? `${trail}.${k}` : k); }
}
const canonDir = path.join(here, "canonical");
const runFiles = [...files.map((f) => [`docs/travel/${f}`, J[f]]),
  ...(fs.existsSync(canonDir) ? fs.readdirSync(canonDir).filter((f) => f.endsWith(".json")).sort().map((f) => [`tools/travel/canonical/${f}`, parse(path.join(canonDir, f))]) : [])];
for (const [rel, o] of runFiles) {
  strings(o, (x, trail) => {
    for (const m of x.matchAll(RUN_ANY)) {
      if (!PLACEHOLDER_RUN.test(m[2])) bad(`${rel} ${trail}`, `vehicle run number ${m[1]}·${"#".repeat(m[2].length)} (committed files use placeholders like ${m[1]}·0001)`);
    }
  });
}

// ------------------------------------------------------------------ local denylist of field ids (never committed)
const denyP = process.env.TRAVEL_DENYLIST;
if (denyP) {
  let deny = [];
  try { deny = read(denyP).split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")); } catch { bad("TRAVEL_DENYLIST", "cannot be read"); }
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)]);
  for (const p of [docs, here].flatMap(walk).sort()) {
    const text = fs.readFileSync(p, "utf8");
    deny.forEach((id, i) => { if (text.includes(id)) bad(path.relative(root, p), `holds a denylisted field id (TRAVEL_DENYLIST entry ${i + 1})`); });
  }
}

// ------------------------------------------------------------------ coverage up to the current step
if (claims) {
  for (const s of order.filter(shipped)) {
    const hasFile = fs.existsSync(path.join(docs, `tc-scenarios-${s}.json`));
    const list = claims.steps?.[s] ?? [];
    if (list.length && !hasFile) bad("tc-claims.json", `${s} claims ids but tc-scenarios-${s}.json does not exist`);
    for (const id of list) if (!covers.get(id)?.has(s)) bad("tc-claims.json", `${s}: no ${s} scenario (or ${s} field case) covers ${id}`);
    for (const id of claims.regression?.[s] ?? []) if (!keeps.has(id) && !covers.has(id)) bad("tc-claims.json", `${s}: no case keeps ${id} fixed`);
  }
}

// ------------------------------------------------------------------ a0-allow.txt
const allowP = path.join(docs, "a0-allow.txt");
if (!fs.existsSync(allowP)) bad("docs/travel/a0-allow.txt", "missing");
else read(allowP).split("\n").forEach((l, i) => {
  if (/^\s*(#|$)/.test(l)) return;
  const m = l.match(/^(\S+) (U1|U3|U7|U9|U10) (LINE \S+ [+-] \S+|COUNT \S+ \S+ \d+->\d+)$/);
  if (!m) bad(`a0-allow.txt:${i + 1}`, `not "<step> <U1|U3|U7|U9|U10> LINE|COUNT …": ${l}`);
  else if (!known(m[1]) && m[1] !== "s1u") bad(`a0-allow.txt:${i + 1}`, `unknown step ${m[1]}`);
});

// ------------------------------------------------------------------ result
if (problems.length) {
  console.log(`check-vectors: ${problems.length} problem(s)`);
  for (const p of problems) console.log("  " + p);
  process.exit(1);
}
if (!quiet) console.log(`check-vectors: ok · ${files.length} files · ${nCases} unit cases · ${nScen} scenarios · current ${current}`);
