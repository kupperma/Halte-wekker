#!/usr/bin/env node
// Self-test of log2events.mjs on a synthetic export (fake install id, a fake day in 2000, made-up run numbers).
// Run: node tools/travel/log2events.test.mjs   (CheckVectorsTest runs it too). Prints "log2events self-test: all passed".
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { look, eta, change, candidate, clockNear, epoch, sessions, events, truth, LINE } from "./log2events.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const tool = path.join(here, "log2events.mjs");
const INSTALL = "0f0f0f0f";
const head = (time) => `2000-01-03T06:00:00Z ${INSTALL} 9.9.9 (999) 2000-01-03 ${time}`;
const LOG = [
  `${head("07:00:00")} ride wait · watching on · bus 999·0001 at Stop A`,
  `${head("07:00:30")} match wait · moving 0 m/s 0 s · no candidates · held by standing`,
  `${head("07:01:00")} match vehicle shown · 999·0001 · no gps: no ovapi match for trip_id 1: not started yet, starts 07:05 · by times`,
  `${head("07:02:00")} match board · rough fixes (±40 m) · n=2 · bus 999·0001 (planned) your way gps 12 s fits | bus 998·0002 timetable off its path 311 m → best 999·0001`,
  `${head("07:02:05")} ride start · by speed · bus 999·0001 · its stop 20 m from you · leg 1/2`,
  `${head("07:10:00")} ride eta · 07:31 over predicted 07:29 · 9000 m left · 40 km/h · 6 stops`,
  `${head("07:20:00")} match on board · n=2 · bus 999·0001 gps 8 s fits | bus 999·0003 gps 9 s going the other way → keep 999·0001`,
  `${head("07:25:00")} ride hand pick · bus 999·0004 (was 999·0001) · from the list`,
  `${head("07:30:00")} ride arrive · by GPS at Stop B`,
  `${head("07:30:10")} ride change · made it · 999 → IC at Hub 1`,
  `${head("07:31:00")} ride change · the 07:41 should be leaving now: look out for it (no live time)`,
  `${head("07:32:00")} ride end · by hand`,
  `garbage line that is not in the export format`,
];

// line parsers
{
  const m = LINE.exec(LOG[3]);
  assert.ok(m, "the export line format parses");
  const e = look(m[8]);
  assert.equal(e.place, "board");
  assert.equal(e.roughAcc, 40);
  assert.equal(e.n, 2);
  assert.equal(e.verdict, "best");
  assert.equal(e.best, "999·0001");
  assert.deepEqual(e.candidates[0], { key: "999·0001", line: "999", kind: "bus", planned: true, yourWay: true, evidence: "gps", gpsAgeS: 12, fits: true });
  assert.equal(e.candidates[1].evidence, "timetable");
  assert.equal(e.candidates[1].fail, "offPath");
  assert.equal(e.candidates[1].failM, 311);
  const w = look("wait · moving 2 m/s 30 s · no candidates · held by standing");
  assert.equal(w.movingMps, 2);
  assert.equal(w.movingS, 30);
  assert.deepEqual(w.candidates, []);
  assert.equal(w.held, "standing");
  const h = look("on board · n=1 · train IC·5555 live 44 s off its path 900 m → switch to IC·6666 · roads split");
  assert.equal(h.place, "home");
  assert.equal(h.verdict, "switch");
  assert.equal(h.best, "IC·6666");
  assert.equal(h.why, "roads split");
  assert.equal(h.candidates[0].kind, "train");
  assert.equal(h.candidates[0].ageS, 44);
  assert.equal(candidate("bus 97·7777 gps 5 s 120 m from its times").fail, "fromTimes");
  assert.equal(look("confirm · not sure (3 fixes, 20 s)").notSure, true);
  const old = look("wait · moving 9 m/s 40 s · candidates bus 95·8888 times fits, bus 98·9999 gps 3 s fits · start bus 95·8888");
  assert.equal(old.verdict, "start");
  assert.equal(old.best, "95·8888");
  assert.equal(old.candidates.length, 2);
  assert.equal(old.candidates[0].evidence, "timetable");
}
{
  const t = epoch("2000-01-03", "07:10:00", 3600);
  assert.equal(t, Date.UTC(2000, 0, 3, 6, 10) / 1000);
  assert.equal(clockNear("00:20", epoch("2000-01-03", "23:50:00", 3600), 3600), epoch("2000-01-04", "00:20:00", 3600), "a clock time after midnight is the next day");
  const p = eta("eta · 07:31 over predicted 07:29 · 9000 m left · 40 km/h · 6 stops", t, "999·0001");
  assert.equal(p.shown, epoch("2000-01-03", "07:31:00", 3600));
  assert.deepEqual(p.times[0], { owner: "999·0001", callIndex: null, stopKey: null, at: epoch("2000-01-03", "07:29:00", 3600), scheduled: null,
    kind: "arr", source: "transitous", asOf: t, origin: "fetched" });
  assert.equal(p.straightM, 9000);
  assert.equal(p.speedKmh, 40);
  assert.equal(p.stopsLeft, 6);
  assert.equal(eta("eta · 07:31 over predicted 07:29 · 800 m left along", t).alongM, 800);
  assert.deepEqual(change("change · made it · 999 → IC at Hub 1", t), { outcome: "made", from: "999", to: "IC" });
  assert.equal(change("change · the 07:41 should be leaving now: look out for it (no live time)", t).call, "lookOut");
  assert.equal(change("change · maybe missing the 07:41", t).call, "maybe");
}

// sessions, events and truth
{
  const rows = LOG.map((l) => LINE.exec(l)).filter(Boolean).map((m) => ({ t: epoch(m[5], m[6], 3600), version: m[3], text: `${m[7]} ${m[8]}`, local: `${m[5]} ${m[6]}` }));
  const ss = sessions(rows);
  assert.deepEqual(ss.map((s) => [s.kind, s.closedBy, s.rows.length]), [["dock", "start", 4], ["ride", "end", 8]]);
  const ride = ss[1], ev = events(ride);
  assert.deepEqual(ev.map((e) => Object.keys(e).find((k) => k !== "t")), ["start", "ridePatch", "look", "user", "arrive", "change", "change", "end"]);
  assert.equal(ev[0].start.vehicleKey, "999·0001");
  assert.equal(ev[0].start.stopM, 20);
  assert.equal(ev[0].start.legNo, 1);
  assert.equal(ev[1].ridePatch.times[0].owner, "999·0001");
  assert.deepEqual(truth(ride, ev, ss), { vehicleKey: "999·0004", from: "hand pick" });
  const dock = ss[0], dev = events(dock);
  assert.ok(dev.some((e) => e.watch?.hold === "waiting"), "held by standing is a waiting hold");
  assert.ok(dev.some((e) => e.watch?.live === false), "by times is no live");
  assert.equal(dev.find((e) => e.watch?.starts)?.watch.starts, epoch("2000-01-03", "07:05:00", 3600), "the shown trip's start (S1u replay anchor)");
  const more = [`${head("07:03:00")} match vehicle shown · 999·0003 · no gps: no ovapi match for trip_id 2 (started 06:58) · not drawn`,
    `${head("07:04:00")} match stand · probably on 999 (40 m, leaves 07:09)`]
    .map((l) => LINE.exec(l)).map((m) => ({ t: epoch(m[5], m[6], 3600), version: m[3], text: `${m[7]} ${m[8]}`, local: `${m[5]} ${m[6]}` }));
  const mev = events({ kind: "dock", start: more[0], rows: more });
  assert.deepEqual(mev[0].watch, { vehicle: "999·0003", live: false, starts: epoch("2000-01-03", "06:58:00", 3600) }, "a not-drawn trip that started");
  assert.deepEqual(mev[1].watch, { line: "999", leaves: epoch("2000-01-03", "07:09:00", 3600) }, "a stand line's departure at your stop");
  assert.deepEqual(truth(dock, dev, ss), { vehicleKey: "999·0001", from: "the next ride start within 10 min" });
}

// the command line: no install id, counts only on stdout, refuses all.txt, --shift and --placeholders
{
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "l2e-"));
  try {
    const log = path.join(dir, "user.txt");
    fs.writeFileSync(log, LOG.join("\n") + "\n");
    const out = path.join(dir, "out");
    const said = execFileSync(process.execPath, [tool, log, "--out", out], { encoding: "utf8" });
    assert.match(said, /12 lines in range, 1 not in the export format; 2 session\(s\)/);
    assert.ok(!/match|ride |Stop|999/.test(said), "stdout holds counts only, never a log line");
    const files = fs.readdirSync(out).sort();
    assert.equal(files.length, 2);
    for (const f of files) assert.ok(!fs.readFileSync(path.join(out, f), "utf8").includes(INSTALL), "the install id is never written");
    const one = path.join(dir, "w.json");
    execFileSync(process.execPath, [tool, log, "--from", "2000-01-03 07:02:00", "--to", "2000-01-03 07:20:00", "--out", one, "--shift", "--placeholders", "--quiet"]);
    const d = JSON.parse(fs.readFileSync(one, "utf8"));
    assert.equal(d.events[0].t, 1797000000);
    assert.equal(d.events.length, 4);
    const s = JSON.stringify(d);
    assert.ok(!s.includes("0001") && s.includes("T999a") && s.includes("T998a") && s.includes("T999b"), "trip ids become placeholders");
    assert.equal(d.events[2].ridePatch.times[0].asOf, 1797000000 + 480, "asOf shifts with the event times");
    const all = path.join(dir, "all.txt");
    fs.copyFileSync(log, all);
    let refused = false;
    try { execFileSync(process.execPath, [tool, all, "--out", path.join(dir, "x")], { encoding: "utf8" }); } catch (e) { refused = e.status === 2; }
    assert.ok(refused && !fs.existsSync(path.join(dir, "x")), "all.txt is refused");
    const mixed = path.join(dir, "export.txt");
    fs.writeFileSync(mixed, LOG.join("\n") + "\n" + LOG[1].replace(INSTALL, "1e1e1e1e").replace(" (999) ", " (999) android ") + "\n");
    refused = false;
    try { execFileSync(process.execPath, [tool, mixed, "--out", path.join(dir, "y")], { encoding: "utf8" }); } catch (e) { refused = e.status === 2; }
    assert.ok(refused && !fs.existsSync(path.join(dir, "y")), "a log of more than one install is refused");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}
console.log("log2events self-test: all passed");
