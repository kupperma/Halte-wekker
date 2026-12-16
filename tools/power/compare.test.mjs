#!/usr/bin/env node
// Self-test of compare.mjs on a synthetic export: made-up install ids, a made-up day in 2001, made-up numbers, the
// lines as docs/power-vectors.json words them. Run: node tools/power/compare.test.mjs (CheckVectorsTest runs it too).
// Prints "power compare self-test: all passed".
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { cost, day, watch, duration, size, median, rates, read, tables } from "./compare.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));

assert.equal(duration("40 s"), 40);
assert.equal(duration("6 min"), 360);
assert.equal(duration("1 h 05"), 3900);
assert.equal(duration("0 min"), 0);
assert.equal(duration("soon"), null);
assert.equal(size("2.0 MB"), 2 * 1048576);
assert.equal(size("59 KB"), 59 * 1024);
assert.equal(median([3, 1, 2]), 2);
assert.equal(median([4, 1, 2, 3]), 2.5);
assert.equal(median([null]), null);

const vectors = JSON.parse(fs.readFileSync(path.join(here, "../../docs/power-vectors.json"), "utf8"));

// the ride's cost line, old (no tail) and new (with the tail from the vectors)
const tail = vectors.rideTail.find((c) => c.name === "Android").tail;
const old = "cost · 08:00–08:40 · 40 min · −4% · GPS best 10 min / 10 m 30 min · 2.0 MB · mobile 1.0 MB · 20 checks · 40 notification updates · CPU 2 min · GPS reduced 75%";
const r = cost(old + tail);
assert.equal(r.minutes, 40);
assert.equal(r.drop, 4);
assert.equal(r.best, 600);
assert.equal(r.reduced, 1800);
assert.equal(r.bytes, 2 * 1048576);
assert.equal(r.mobile, 1048576);
assert.equal(r.checks, 20);
assert.equal(r.updates, 40);
assert.equal(r.cpu, 120);
assert.equal(r.platform, "android");
assert.equal(r.version, "0.23.0 (111)");
assert.equal(r.mAh, 85);
const rt = rates(r);
assert.equal(rt.perHour, 6);
assert.equal(rt.bestShare, 0.25);
assert.equal(rt.updates, 1);
assert.equal(cost("cost · 08:00–08:10 · 10 min · charging · GPS off · 0.1 MB · 2 checks · 3 LA updates · CPU 40 s").platform, "ios");
assert.equal(rates(cost("cost · 08:00–08:10 · 10 min · −1% · GPS off · 0.1 MB · 2 checks · 3 LA updates · CPU 40 s")), null);   // too short
assert.equal(cost("ride start · something else"), null);

// the day and watch lines exactly as the vectors have them
const dayLine = vectors.day.map((c) => c.line).find((l) => l.includes("outside rides"));
const d = day(dayLine);
assert.ok(d.full > 0 && d.bytes > 0 && d.wakes > 0 && d.offPerHour > 0 && d.version, JSON.stringify(d));
const watchLine = vectors.watches.map((c) => c.line).find(Boolean);
const w = watch(watchLine);
assert.ok(w.seconds > 0 && w.requests != null && w.version, JSON.stringify(w));

// a whole synthetic export: two installs, one on two versions
const L = (install, app, text) => `2001-03-04T06:00:00Z ${install} ${app} 2001-03-04 07:00:00 ride ${text}`;
const exp = [
  L("aaaaaaaa", "0.22.15 (110) Android", old),
  L("aaaaaaaa", "0.22.15 (110) Android", old.replace("−4%", "−6%")),
  L("aaaaaaaa", "0.23.0 (111) Android", old.replace("−4%", "−2%") + " · version 0.23.0 (111)"),
  L("bbbbbbbb", "0.56.0 (238)", "cost · 08:00–08:30 · 30 min · −3% · GPS best 30 min · 1.0 MB · 10 checks · 30 LA updates · CPU 1 min · version 0.56.0 (238)"),
  L("bbbbbbbb", "0.56.0 (238)", dayLine),
  L("bbbbbbbb", "0.56.0 (238)", watchLine),
  "not a line",
].join("\n");
const data = read(exp);
assert.equal(data.rides.length, 4);
assert.equal(data.days.length, 1);
assert.equal(data.watches.length, 1);
const out = tables(data);
const text = out.join("\n");
assert.ok(text.includes("android 0.22.15 (110) · 2 rides · 7.5 %/h"), text);
assert.ok(text.includes("android 0.23.0 (111) · 1 rides · 3.0 %/h"), text);
assert.ok(text.includes("ios 0.56.0 (238) · 1 rides · 6.0 %/h · best GPS 100%"), text);
assert.ok(text.includes("install 1: android 0.22.15 (110) 2× 7.5 %/h, best 25% → android 0.23.0 (111) 1× 3.0 %/h, best 25%"), text);
assert.ok(!text.includes("aaaaaaaa") && !text.includes("bbbbbbbb"), "never an install id");
assert.ok(!text.includes("07:00:00") && !text.includes("2001-03-04"), "never a line's time");

// the command line
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "power-compare-"));
const f = path.join(dir, "logs.txt");
fs.writeFileSync(f, exp);
const cli = execFileSync(process.execPath, [path.join(here, "compare.mjs"), f, "--min", "20"], { encoding: "utf8" });
assert.equal(cli.trim(), text.trim());
fs.rmSync(dir, { recursive: true, force: true });

console.log("power compare self-test: all passed");
