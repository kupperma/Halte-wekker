#!/usr/bin/env node
// tools/travel/log2events.mjs: turn an exported field log into travel-core events, per session (VECTORS-PLAN 7.3).
//
//   node tools/travel/log2events.mjs <log.txt> --out <dir>            one <session>.events.json per session
//   node tools/travel/log2events.mjs <log.txt> --out <file.json> --from "<local start>" --to "<local end>"
//                                                                     one draft of that window (a field case to curate)
//   options: --from/--to "YYYY-MM-DD HH:MM:SS" (local, inclusive), --tz <s east of UTC> (default 3600),
//            --shift (t = 1797000000 + seconds since the first event), --placeholders (vehicle keys become T305a,
//            T-IC-A, …; long digit runs in texts become <id>), --quiet
//
// The log is the app's export: "<received UTC> <install8> <version> (<build>) <local date> <local time> <kind> <line>".
// Output stays local (a scratch dir): it is never committed. It never writes the install id or coordinates (the log has
// none) and refuses the shared all.txt (by name, and any log of more than one install). Printed to stdout: aggregate counts only, never a log line.
// Sessions: a dock session runs from "ride wait · watching on" to a start, "watching off" or the next "watching on";
// a ride from "ride start" to "ride end". Events: look (match wait|board|on board|confirm|detect|home|choose),
// ridePatch (ride eta), watch (watching on/off/again, held by standing, by times, the shown trip's start, a stand
// departure), change (ride change …),
// and the truth markers start, end, arrive, pick. Node 18+, no dependencies.
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const BASE = 1797000000;
const argv = process.argv.slice(2);
const opt = (k) => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : undefined; };
const flag = (k) => argv.includes(k);
const VALUED = new Set(["--out", "--from", "--to", "--tz"]);
const input = argv.find((a, i) => !a.startsWith("--") && !(i > 0 && VALUED.has(argv[i - 1])));
const out = opt("--out");
const tz = Number(opt("--tz") ?? 3600);
const from = opt("--from"), to = opt("--to");
const shift = flag("--shift"), placeholders = flag("--placeholders"), quiet = flag("--quiet");

export const LINE = /^(\S+) (\S+) (\S+) \((\d+)\) (\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}:\d{2}) (ride|match) (.*)$/;
const TRAIN = /^(IC|ICD|ICE|ICNG|SPR|Sprinter|Intercity|EC|THA|EST|RE|RB|L|P|S\d*|NS|IR|Thalys|Eurostar|Trein|train)$/i;

/** Local "YYYY-MM-DD" + "HH:MM:SS" → epoch seconds, with the fixed offset tz. */
export function epoch(date, time, tzS = tz) {
  const [y, m, d] = date.split("-").map(Number);
  const [hh, mm, ss] = time.split(":").map(Number);
  return Date.UTC(y, m - 1, d, hh, mm, ss ?? 0) / 1000 - tzS;
}
/** "HH:MM" said on a line at absolute `t` → the absolute time nearest to t (a clock time may be the next or last day). */
export function clockNear(hhmm, t, tzS = tz) {
  const [h, m] = hhmm.split(":").map(Number);
  const local = t + tzS;
  const day = Math.floor(local / 86400) * 86400;
  let c = day + h * 3600 + m * 60 - tzS;
  if (c - t > 12 * 3600) c -= 86400;
  if (t - c > 12 * 3600) c += 86400;
  return c;
}
const kindOf = (line) => (TRAIN.test(line) ? "train" : "bus");
const num = (s) => (s == null ? undefined : Number(s));

/** One candidate of a look line: "999·0001 (planned) your way gps 20 s off its path 300 m". */
export function candidate(s) {
  s = s.trim();
  const planned = /^planned (\S*) not in answer$/.exec(s);
  if (planned) return { missingPlanned: planned[1] };
  const m = /^(?:(bus|train) )?([^\s·]+)·(\S+)\s*(.*)$/.exec(s);
  if (!m) return null;
  const [, kindWord, line, run, restAll] = m;
  let rest = restAll;
  const c = { key: `${line}·${run}`, line, kind: kindWord ?? kindOf(line) };
  if (/\(planned\)/.test(rest)) { c.planned = true; rest = rest.replace("(planned)", "").trim(); }
  if (/\byour way\b/.test(rest)) { c.yourWay = true; rest = rest.replace(/\byour way\b/, "").trim(); }
  const ev = /^(gps|live|timetable|times|route)\b\s*(.*)$/.exec(rest);
  if (ev) {
    c.evidence = ev[1] === "times" ? "timetable" : ev[1];
    rest = ev[2];
    const age = /^(\d+) s\b\s*(.*)$/.exec(rest);
    if (age) { if (c.evidence === "gps") c.gpsAgeS = Number(age[1]); else c.ageS = Number(age[1]); rest = age[2]; }
  } else {
    const own = /^(\d+) m (\d+) s$/.exec(rest);          // "by their own gps" rows: "0 m 28 s"
    if (own) { c.evidence = "gps"; c.offM = Number(own[1]); c.gpsAgeS = Number(own[2]); rest = ""; }
  }
  if (rest) {
    let f;
    if ((f = /^off its path(?: (\d+) m)?$/.exec(rest))) { c.fail = "offPath"; if (f[1]) c.failM = Number(f[1]); }
    else if (rest === "going the other way") c.fail = "otherWay";
    else if ((f = /^(\d+) m from its times$/.exec(rest))) { c.fail = "fromTimes"; c.failM = Number(f[1]); }
    else if ((f = /^wrong speed \(you (\d+) m\/s, it (\d+)\)$/.exec(rest))) { c.fail = "wrongSpeed"; c.youMps = Number(f[1]); c.itMps = Number(f[2]); }
    else if ((f = /^drifting (\d+) m\/s$/.exec(rest))) { c.fail = "drifting"; c.driftMps = Number(f[1]); }
    else if (rest === "too few fixes") c.fail = "fewFixes";
    else if (rest === "standing by its times") c.fail = "standing";
    else if (rest === "fits") c.fits = true;
    else if (rest === "no times now") c.fail = "noTimes";
    else if (rest === "elsewhere") c.fail = "elsewhere";
    else c.note = rest;
  }
  return c;
}

/** A match look line ("board · n=4 · a | b → best x") → the look event, or null. */
export function look(text) {
  const m = /^(wait|board|on board|confirm|detect|home|choose) · (.*)$/.exec(text);
  if (!m) return null;
  const [, place, body] = m;
  const e = { place: place === "on board" ? "home" : place, logPlace: place };
  let b = body;
  let x;
  if ((x = /^moving (\d+(?:\.\d+)?) m\/s (\d+) s\b ?·? ?(.*)$/.exec(b))) { e.movingMps = Number(x[1]); e.movingS = Number(x[2]); b = x[3]; }
  if ((x = /^rough fixes \(±(\d+) m\)(?::[^·]*)? ?·? ?(.*)$/.exec(b))) { e.roughAcc = Number(x[1]); b = x[2]; }
  if ((x = /^not sure \((\d+) fix(?:es)?, (\d+) s\)$/.exec(b))) { e.notSure = true; e.fixes = Number(x[1]); e.fixS = Number(x[2]); return e; }
  if ((x = /^(.*?) ?·? ?held by (.*)$/.exec(b))) { e.held = x[2].trim(); b = x[1]; }
  if (/no candidates/.test(b)) e.candidates = [];
  if ((x = /^(?:bus|train) (\S+) · not started: (.*)$/.exec(b))) { e.vehicle = x[1]; e.notStarted = x[2]; return e; }
  if ((x = /^(?:bus|train) (\S+) · got on at its stop (\d+) of (\d+)(?:, (\d+) m from where the way had it)?/.exec(b))) {
    e.vehicle = x[1]; e.gotOnStop = Number(x[2]); e.stopCount = Number(x[3]); if (x[4]) e.offWayM = Number(x[4]); return e;
  }
  if ((x = /^(?:bus|train) (\S+) · way on: (.*)$/.exec(b))) { e.vehicle = x[1]; e.wayOn = x[2]; return e; }
  if ((x = /^can't tell (\S+) from (\S+): (.*)$/.exec(b))) { e.cannotTell = [x[1], x[2]]; e.why = x[3]; return e; }
  // the verdict: "→ none | best X | keep X | switch to X", maybe "· why"; older lines end "· start bus X"
  const arrow = b.lastIndexOf(" → ");
  if (arrow >= 0) {
    const v = b.slice(arrow + 3), w = /^(none|best (.+?)|keep (.+?)|switch to (.+?))(?: · (.*))?$/.exec(v);
    if (w) {
      b = b.slice(0, arrow);
      e.verdict = w[2] ? "best" : w[3] ? "keep" : w[4] ? "switch" : "none";
      e.best = w[2] ?? w[3] ?? w[4] ?? null;
      if (w[5]) e.why = w[5];
    }
  }
  if ((x = /^(.*) · start ((?:bus|train) \S+)$/.exec(b))) { b = x[1]; e.verdict = "start"; e.best = vehicleOf(x[2]) ?? x[2].split(" ")[1]; }
  if ((x = /n=(\d+) · (.*)$/.exec(b))) {
    e.n = Number(x[1]);
    e.candidates = x[2].split(" | ").map(candidate).filter(Boolean);
  } else if ((x = /(?:^|· )candidates (.*)$/.exec(b))) {
    e.candidates = x[1].split(", ").map(candidate).filter(Boolean);
    e.n = e.candidates.length;
  }
  const miss = e.candidates?.find((c) => c.missingPlanned);
  if (miss) { e.plannedMissing = miss.missingPlanned; e.candidates = e.candidates.filter((c) => !c.missingPlanned); }
  return e;
}

/** A "ride eta" line → the ridePatch fields; the predicted time is a transitous live TimeIn as of the line's time. */
export function eta(text, t, owner) {
  const again = /^eta · the prediction again \((\d{1,2}:\d{2})\)/.exec(text);
  if (again) return { predictionAgain: clockNear(again[1], t) };
  const m = /^eta · (\d{1,2}:\d{2}) over predicted (\d{1,2}:\d{2})(.*)$/.exec(text);
  if (!m) return null;
  const p = { shown: clockNear(m[1], t), times: [{ owner: owner ?? null, callIndex: null, stopKey: null, at: clockNear(m[2], t), scheduled: null,
    kind: "arr", source: "transitous", asOf: t, origin: "fetched" }] };
  let x;
  if ((x = /· (\d+) m left( along)?/.exec(m[3]))) p[x[2] ? "alongM" : "straightM"] = Number(x[1]);
  if ((x = /· (\d+) km\/h/.exec(m[3]))) p.speedKmh = Number(x[1]);
  if ((x = /· (\d+) stops?\b/.exec(m[3]))) p.stopsLeft = Number(x[1]);
  return p;
}

/** A "ride change" line → the change event. */
export function change(text, t) {
  const m = /^change · (.*)$/.exec(text);
  if (!m) return null;
  const s = m[1];
  let x;
  if ((x = /^(made it|missed it) · (\S+) → (\S+) at (.*)$/.exec(s))) return { outcome: x[1] === "made it" ? "made" : "missed", from: x[2], to: x[3] };
  if ((x = /^choices: (.*)$/.exec(s))) {
    return { choices: x[1].split(", ").map((c) => {
      const y = /^(\S+) (\d{1,2}:\d{2})(?: (\S+))? → (\d{1,2}:\d{2})/.exec(c);
      return y ? { line: y[1], dep: clockNear(y[2], t), where: y[3] ?? null, arr: clockNear(y[4], t) } : { text: c };
    }) };
  }
  if ((x = /^the (\d{1,2}:\d{2}) should be leaving now: look out for it \((.*)\)$/.exec(s))) return { call: "lookOut", dep: clockNear(x[1], t), why: x[2] };
  if ((x = /^maybe missing the (\d{1,2}:\d{2})/.exec(s))) return { call: "maybe", dep: clockNear(x[1], t) };
  if ((x = /^You’ll miss the (\d{1,2}:\d{2}) — take (?:bus (\S+) at |the )(\d{1,2}:\d{2})/.exec(s))) {
    return { call: "missed", dep: clockNear(x[1], t), instead: { line: x[2] ?? null, dep: clockNear(x[3], t) } };
  }
  if ((x = /^the (\d{1,2}:\d{2}) is still at or before the stop by its own GPS/.exec(s))) return { call: "notMissed", dep: clockNear(x[1], t) };
  if ((x = /^no ride instead from the change: tight, run for the (\d{1,2}:\d{2})/.exec(s))) return { call: "tight", dep: clockNear(x[1], t) };
  if ((x = /^faster: (\S+) (\d{1,2}:\d{2})/.exec(s))) return { faster: { line: x[1], dep: clockNear(x[2], t) } };
  return { other: s.split(" ")[0] };
}

/** The vehicle key of a "ride start" or "ride hand pick" line ("bus 999·0001", "train IC·5555"). */
export const vehicleOf = (text) => /\b(?:bus|train) ([^\s·]+·\S+)/.exec(text)?.[1] ?? null;

/** Splits parsed lines into sessions (VECTORS-PLAN 7.3 rule 1) and builds each one's events. */
export function sessions(rows) {
  const done = [];
  let dock = null, ride = null;
  const open = (kind, r) => ({ kind, start: r, rows: [] });
  const close = (s, why) => { if (s) { s.closedBy = why; done.push(s); } return null; };
  for (const r of rows) {
    const x = r.text;
    if (/^ride wait · watching on\b/.test(x)) { dock = close(dock, "next watching on"); dock = open("dock", r); }
    if (/^ride start\b/.test(x)) { dock = close(dock, "start"); ride = close(ride, "next start"); ride = open("ride", r); }
    if (dock) dock.rows.push(r);
    if (ride) ride.rows.push(r);
    if (/^ride wait · watching off\b/.test(x)) dock = close(dock, "off");
    if (/^ride end\b/.test(x)) ride = close(ride, "end");
  }
  close(dock, "log end");
  close(ride, "log end");
  return done.sort((a, b) => a.start.t - b.start.t || (a.kind < b.kind ? -1 : 1));
}

export function events(s) {
  const ev = [];
  let vehicle = s.kind === "ride" ? vehicleOf(s.start.text) : null;
  for (const r of s.rows) {
    const x = r.text, t = r.t;
    let m, e;
    if ((m = /^match (.*)$/.exec(x)) && (e = look(m[1]))) {
      ev.push({ t, look: e });
      if (e.place === "wait" && e.held === "standing") ev.push({ t, watch: { hold: "waiting" } });
    } else if ((m = /^match vehicle shown · (\S+) · no gps: (.*) · (?:by times|not drawn)$/.exec(x))) {
      // (S1u) the trip's start at its first stop ("not started yet, starts 08:01", "(started 07:52)"): the earliest the
      // docked ride can leave your stop, so the replay's watch anchor (the log has no departure at your stop)
      const st = /(?:starts |\(started )(\d{1,2}:\d{2})\b/.exec(m[2]);
      ev.push({ t, watch: { vehicle: m[1], live: false, ...(st ? { starts: clockNear(st[1], t) } : {}) } });
    } else if ((m = /^match stand · probably on (\S+) \((\d+) m, leaves (\d{1,2}:\d{2})\)$/.exec(x))) {
      ev.push({ t, watch: { line: m[1], leaves: clockNear(m[3], t) } });        // (S1u) its departure at your stop
    }
    else if ((m = /^ride wait · watching (on|off|again)\b(?: · (.*))?$/.exec(x))) ev.push({ t, watch: { watching: m[1] !== "off", again: m[1] === "again", why: m[2] ?? "" } });
    else if ((m = /^ride (eta · .*)$/.exec(x)) && (e = eta(m[1], t, vehicle))) ev.push({ t, ridePatch: e });
    else if ((m = /^ride (change · .*)$/.exec(x)) && (e = change(m[1], t))) ev.push({ t, change: e });
    else if (/^ride start\b/.test(x)) {
      vehicle = vehicleOf(x) ?? vehicle;
      const how = /^ride start · ([^·]+)/.exec(x)?.[1].trim();
      const leg = /leg (\d+)\/(\d+)/.exec(x);
      const stop = /its stop (\d+|\?) m from you/.exec(x);
      ev.push({ t, start: { vehicleKey: vehicleOf(x), how, legNo: num(leg?.[1]), legCount: num(leg?.[2]), stopM: stop && stop[1] !== "?" ? Number(stop[1]) : null } });
    } else if ((m = /^ride end · (.*)$/.exec(x))) ev.push({ t, end: { how: m[1] } });
    else if ((m = /^ride arrive · (.*)$/.exec(x))) ev.push({ t, arrive: { by: /^by (\S+)/.exec(m[1])?.[1] ?? null, notYet: /^not yet/.test(m[1]), vehicleKey: vehicle } });
    else if ((m = /^ride hand pick · (.*)$/.exec(x))) {
      const k = vehicleOf(m[1]);
      if (k) vehicle = k;
      ev.push({ t, user: { pick: k, byLocation: /none of these/.test(m[1]) } });
    }
  }
  return ev;
}

/** The truth of a session (rule 6): a hand pick, else "switch to … roads split", else the vehicle at "ride arrive",
 *  else the started vehicle; a dock session takes the next ride start within 10 min of its last line. */
export function truth(s, ev, all) {
  const last = (f) => [...ev].reverse().find(f);
  let e;
  if ((e = last((x) => x.user?.pick))) return { vehicleKey: e.user.pick, from: "hand pick" };
  if ((e = last((x) => x.look?.verdict === "switch" && /roads split/.test(x.look.why ?? "")))) return { vehicleKey: e.look.best, from: "switch, roads split" };
  if ((e = last((x) => x.start && /switch/.test(x.start.how ?? "") && x.start.vehicleKey))) return { vehicleKey: e.start.vehicleKey, from: "switch" };
  if ((e = last((x) => x.arrive?.vehicleKey && !x.arrive.notYet))) return { vehicleKey: e.arrive.vehicleKey, from: "ride arrive" };
  if ((e = ev.find((x) => x.start?.vehicleKey))) return { vehicleKey: e.start.vehicleKey, from: "ride start" };
  if (s.kind === "dock") {
    const end = s.rows[s.rows.length - 1].t;
    const r = all.find((o) => o.kind === "ride" && o.start.t >= s.start.t && o.start.t - end <= 600);
    const k = r && vehicleOf(r.start.text);
    if (k) return { vehicleKey: k, from: "the next ride start within 10 min" };
  }
  return null;
}

/** Placeholder ids (VECTORS-PLAN 2): 999·0001 → T999a, 999·0003 → T999b, IC·5555 → T-IC-A, in the order first seen. */
export function placeholderMap(ev) {
  const map = new Map(), per = new Map();
  const visit = (x) => {
    if (typeof x === "string") {
      for (const k of x.match(/[^\s·|(]+·\d+/g) ?? []) {
        if (map.has(k)) continue;
        const line = k.split("·")[0];
        const n = per.get(line) ?? 0;
        per.set(line, n + 1);
        map.set(k, kindOf(line) === "train" ? `T-${line}-${String.fromCharCode(65 + (n % 26))}` : `T${line}${String.fromCharCode(97 + (n % 26))}`);
      }
    } else if (Array.isArray(x)) x.forEach(visit);
    else if (x && typeof x === "object") Object.values(x).forEach(visit);
  };
  visit(ev);
  return map;
}
function rewrite(x, map) {
  if (typeof x === "string") {
    let s = x;
    for (const [k, v] of map) s = s.split(k).join(v);
    return s.replace(/\d{6,}/g, "<id>");
  }
  if (Array.isArray(x)) return x.map((y) => rewrite(y, map));
  if (x && typeof x === "object") return Object.fromEntries(Object.entries(x).map(([k, v]) => [k, rewrite(v, map)]));
  return x;
}

const TIMES = new Set(["t", "shown", "dep", "arr", "at", "asOf", "scheduled", "starts", "leaves"]);
/** --shift: every absolute time (t, shown, dep, arr, at, asOf, scheduled, starts, leaves) moves to 1797000000 + seconds since t0. */
export function shifted(x, t0, key = "") {
  if (typeof x === "number") return TIMES.has(key) && x > 1e8 ? BASE + (x - t0) : x;
  if (Array.isArray(x)) return x.map((y) => shifted(y, t0, key));
  if (x && typeof x === "object") return Object.fromEntries(Object.entries(x).map(([k, v]) => [k, shifted(v, t0, k)]));
  return x;
}

function main() {
  if (!input || !out) {
    console.log("usage: log2events.mjs <log.txt> --out <dir | file.json> [--from \"YYYY-MM-DD HH:MM:SS\"] [--to …] [--tz 3600] [--shift] [--placeholders]");
    process.exit(2);
  }
  if (path.basename(input) === "all.txt") { console.log("log2events: refuses all.txt (other users' logs are only counted, never replayed)"); process.exit(2); }
  const lo = from ? epoch(...from.split(" ")) : -Infinity, hi = to ? epoch(...to.split(" ")) : Infinity;
  let skipped = 0;
  const rows = [];
  const versions = new Map(), installs = new Set();
  for (const raw of fs.readFileSync(input, "utf8").split("\n")) {
    if (!raw.trim()) continue;
    const f = raw.split(" ", 2);                     // every export line, whatever its format: "<received UTC> <install> …"
    if (/^\d{4}-\d{2}-\d{2}T/.test(f[0]) && f[1]) installs.add(f[1]);
    const m = LINE.exec(raw);
    if (!m) { skipped++; continue; }
    const t = epoch(m[5], m[6]);
    if (t < lo || t > hi) continue;
    rows.push({ t, version: `${m[3]} (${m[4]})`, text: `${m[7]} ${m[8]}`, local: `${m[5]} ${m[6]}` });
    versions.set(m[3], (versions.get(m[3]) ?? 0) + 1);
  }
  if (installs.size > 1) { console.log(`log2events: refuses a log of ${installs.size} installs (a shared log: only counted, never replayed)`); process.exit(2); }
  rows.sort((a, b) => a.t - b.t);
  const single = out.endsWith(".json");
  const ss = single ? [{ kind: "window", start: rows[0], rows, closedBy: "window" }] : sessions(rows);
  if (!single) fs.mkdirSync(out, { recursive: true });
  const kinds = {}, written = new Set();
  let nEv = 0;
  for (const s of ss) {
    if (!s.start) continue;
    let ev = events(s);
    const tr = truth(s, ev, ss);
    const t0 = s.start.t;
    if (shift) ev = shifted(ev, t0);
    let doc = { about: "DRAFT from a field log (VECTORS-PLAN 7.3). Local only: never commit. Curate per VECTORS-PLAN 6 and DECISIONS.",
      session: s.kind, version: s.start.version, tz, shifted: shift, closedBy: s.closedBy, truth: tr, events: ev };
    if (placeholders) { const map = placeholderMap(doc); doc = rewrite(doc, map); doc.placeholders = map.size; }
    for (const e of ev) for (const k of Object.keys(e)) if (k !== "t") kinds[k] = (kinds[k] ?? 0) + 1;
    nEv += ev.length;
    let name = single ? out : path.join(out, `${s.start.local.replace(/[-: ]/g, "").slice(0, 14)}-${s.kind}.events.json`);
    for (let k = 2; !single && written.has(name); k++) name = name.replace(/(-\d+)?\.events\.json$/, `-${k}.events.json`);
    written.add(name);
    fs.writeFileSync(name, JSON.stringify(doc, null, 1) + "\n");
  }
  if (!quiet) {
    console.log(`log2events: ${rows.length} lines in range, ${skipped} not in the export format; ${ss.length} session(s), ${nEv} events`);
    console.log(`  events: ${Object.entries(kinds).sort().map(([k, v]) => `${k} ${v}`).join(", ") || "none"}`);
    console.log(`  versions: ${[...versions].map(([v, n]) => `${v} ${n}`).join(", ")}`);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) main();
