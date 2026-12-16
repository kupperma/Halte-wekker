#!/usr/bin/env node
// tools/power/compare.mjs: the battery and data log's shared lines per app version, for the before and after of each
// power change (power P1, measure-L12; the lines: docs/logs-export.md › "Measuring the battery and data first").
//
//   node tools/power/compare.mjs logs.txt [--min 20]
//       logs.txt: an export as text (docs/logs-export.md › Export, `format=text`). Tabulates, per platform and app
//       version: the unplugged rides of `--min` minutes or more (`cost ·`: battery %/h, the best GPS's share, lock-screen
//       updates, checks, CPU seconds, MB and mobile MB per minute), the days (`day ·`: the battery outside rides, wakes,
//       full GPS, MB, CPU, behind the screen) and the watches (`watch cost ·`, per kind). Then, per install that ran two
//       versions or more, its rides' medians per version: the pairs to compare.
//
// The recipe for a power change: two weeks before and after it per install, and the CI budgets (`budgets` in
// docs/power-vectors.json, RideSaverTest / RideSaverTests). Medians, not means: one odd ride doesn't move them.
// Prints aggregates only: never an install id or a log line (installs are numbered 1, 2, … in the order met).
// Node 18+, no dependencies. Self-test: node tools/power/compare.test.mjs.
import fs from "node:fs";
import { pathToFileURL } from "node:url";

/** "<received> <install> <app version> <phone date> <phone time> [ride|match|net] <text>" (the export's text lines). */
export const LINE = /^(\S+) (\S+) (.+?) (\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}:\d{2}) (?:(ride|match|net) )?(.*)$/;

/** "40 s", "6 min", "1 h 05", "0 min" → seconds (null: not a duration). */
export function duration(s) {
  s = (s ?? "").trim();
  let m = s.match(/^(\d+) h (\d+)$/);
  if (m) return (Number(m[1]) * 60 + Number(m[2])) * 60;
  m = s.match(/^(\d+) min$/);
  if (m) return Number(m[1]) * 60;
  m = s.match(/^(\d+) s$/);
  if (m) return Number(m[1]);
  return null;
}

/** "2.1 MB", "20 MB", "59 KB" → bytes (null: not a size). */
export function size(s) {
  const m = (s ?? "").trim().match(/^(\d+(?:\.\d+)?) (MB|KB)$/);
  if (!m) return null;
  return Number(m[1]) * (m[2] === "MB" ? 1048576 : 1024);
}

/** "−4%" → 4, "−<1%" → 0.5; null: charging or not known. */
function drop(s) {
  const m = (s ?? "").match(/^[−-](<)?(\d+)%$/);
  if (!m) return null;
  return m[1] ? 0.5 : Number(m[2]);
}

function version(parts) {
  const v = parts.find((p) => p.startsWith("version "));
  return v ? v.slice(8) : null;
}

/** A `cost ·` line (both apps): its numbers; null when it isn't one. */
export function cost(text) {
  if (!text.startsWith("cost · ")) return null;
  const p = text.slice(7).split(" · ");
  const r = { minutes: null, unplugged: true, drop: null, best: 0, reduced: 0, bytes: null, mobile: 0, checks: null, updates: null, cpu: null, mAh: null, version: version(p), platform: null };
  for (const x of p) {
    let m;
    if ((m = x.match(/^(\d+) min( \(\d+ legs\))?$/)) && r.minutes == null) r.minutes = Number(m[1]);
    else if (x === "charging") r.unplugged = false;
    else if (drop(x) != null) r.drop = drop(x);
    else if (x.startsWith("GPS ") && !x.startsWith("GPS reduced")) {
      for (const g of x.slice(4).split(" / ")) {
        const q = g.match(/^(best|10 m|100 m) (.+)$/);
        if (!q) continue;
        const s = duration(q[2]) ?? 0;
        if (q[1] === "best") r.best += s; else r.reduced += s;
      }
    } else if (r.bytes == null && size(x.replace(/ \(body size\)$/, "")) != null) r.bytes = size(x.replace(/ \(body size\)$/, ""));
    else if ((m = x.match(/^mobile (.+)$/))) r.mobile = size(m[1]) ?? 0;
    else if ((m = x.match(/^(\d+) checks$/))) r.checks = Number(m[1]);
    else if ((m = x.match(/^(\d+) (notification|LA) updates$/))) { r.updates = Number(m[1]); r.platform = m[2] === "LA" ? "ios" : "android"; }
    else if ((m = x.match(/^CPU (.+)$/))) r.cpu = duration(m[1]);
    else if ((m = x.match(/^(\d+) mAh$/))) r.mAh = Number(m[1]);
  }
  return r.minutes == null ? null : r;
}

/** A `day ·` line: its numbers; null when it isn't one. */
export function day(text) {
  if (!text.startsWith("day · ")) return null;
  const p = text.slice(6).split(" · ");
  const r = { full: null, bytes: null, mobile: null, cpu: null, behind: null, offPerHour: null, wakes: null, version: version(p) };
  for (const x of p) {
    let m;
    if ((m = x.match(/^GPS full (.+)$/))) r.full = duration(m[1]);
    else if ((m = x.match(/^(.+) in (\d+) requests/))) r.bytes = size(m[1]);
    else if ((m = x.match(/^mobile (.+)$/))) r.mobile = size(m[1]);
    else if ((m = x.match(/^CPU (.+)$/))) r.cpu = duration(m[1]);
    else if ((m = x.match(/^behind (.+)$/))) r.behind = duration(m[1]);
    else if ((m = x.match(/^outside rides (\d+(?:\.\d+)?) %\/h$/))) r.offPerHour = Number(m[1]);
    else if ((m = x.match(/^wakes (\d+)/))) r.wakes = Number(m[1]);
  }
  return r;
}

/** A `watch cost ·` line: its numbers; null when it isn't one. */
export function watch(text) {
  if (!text.startsWith("watch cost · ")) return null;
  const p = text.slice(13).split(" · ");
  const r = { kind: p[0], seconds: duration(p[1]), full: 0, cheap: 0, requests: null, bytes: null, drop: null, version: version(p) };
  for (const x of p.slice(2)) {
    let m;
    if ((m = x.match(/^full GPS (.+)$/))) r.full = duration(m[1]) ?? 0;
    else if ((m = x.match(/^cheap (.+)$/))) r.cheap = duration(m[1]) ?? 0;
    else if ((m = x.match(/^(\d+) requests/))) r.requests = Number(m[1]);
    else if (r.bytes == null && size(x) != null) r.bytes = size(x);
    else if (drop(x) != null) r.drop = drop(x);
  }
  return r.seconds == null ? null : r;
}

export function median(xs) {
  const v = xs.filter((x) => x != null && Number.isFinite(x)).sort((a, b) => a - b);
  if (!v.length) return null;
  const i = Math.floor(v.length / 2);
  return v.length % 2 ? v[i] : (v[i - 1] + v[i]) / 2;
}

/** One ride's rates (per hour or minute), or null when it's too short or not unplugged. */
export function rates(r, min = 20) {
  if (!r.unplugged || r.drop == null || r.minutes < min) return null;
  const m = r.minutes;
  const gps = r.best + r.reduced;
  return {
    perHour: r.drop / (m / 60), bestShare: gps > 0 ? r.best / gps : null, updates: r.updates == null ? null : r.updates / m,
    checks: r.checks == null ? null : r.checks / m, cpu: r.cpu == null ? null : r.cpu / m,
    mb: r.bytes == null ? null : r.bytes / 1048576 / m, mobile: r.mobile / 1048576 / m,
  };
}

/** All of an export's lines, read: rides, days and watches with their install number, platform and version. */
export function read(text) {
  const installs = new Map();
  const out = { rides: [], days: [], watches: [] };
  for (const raw of text.split("\n")) {
    const l = raw.match(LINE);
    if (!l) continue;
    const [, , install, app, , , , body] = l;
    if (!installs.has(install)) installs.set(install, installs.size + 1);
    const n = installs.get(install);
    const platform = /android/i.test(app) ? "android" : null;
    const appVersion = app.replace(/ android$/i, "").trim();
    let x;
    if ((x = cost(body))) out.rides.push({ ...x, install: n, platform: x.platform ?? platform ?? "ios", version: x.version ?? appVersion });
    else if ((x = day(body))) out.days.push({ ...x, install: n, platform: platform ?? "ios", version: x.version ?? appVersion });
    else if ((x = watch(body))) out.watches.push({ ...x, install: n, platform: platform ?? "ios", version: x.version ?? appVersion });
  }
  return out;
}

function group(list, key) {
  const g = new Map();
  for (const x of list) { const k = key(x); if (!g.has(k)) g.set(k, []); g.get(k).push(x); }
  return [...g.entries()].sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
}

const f1 = (x, d = 1) => (x == null ? "?" : x.toFixed(d));

/** The tables, as lines of text. */
export function tables(data, min = 20) {
  const lines = [];
  lines.push(`Rides (unplugged, ${min} min or more), medians:`);
  for (const [k, rs] of group(data.rides, (r) => `${r.platform} ${r.version}`)) {
    const rt = rs.map((r) => rates(r, min)).filter(Boolean);
    if (!rt.length) continue;
    const md = (f) => median(rt.map(f));
    lines.push(`  ${k} · ${rt.length} rides · ${f1(md((r) => r.perHour))} %/h · best GPS ${f1(md((r) => r.bestShare) == null ? null : md((r) => r.bestShare) * 100, 0)}%` +
      ` · updates ${f1(md((r) => r.updates), 2)}/min · checks ${f1(md((r) => r.checks), 2)}/min · CPU ${f1(md((r) => r.cpu))} s/min` +
      ` · ${f1(md((r) => r.mb), 2)} MB/min · mobile ${f1(md((r) => r.mobile), 2)} MB/min`);
  }
  lines.push("Days, medians:");
  for (const [k, ds] of group(data.days.filter((d) => d.version && !d.version.includes(",")), (d) => `${d.platform} ${d.version}`)) {
    const md = (f) => median(ds.map(f));
    lines.push(`  ${k} · ${ds.length} days · outside rides ${f1(md((d) => d.offPerHour))} %/h · wakes ${f1(md((d) => d.wakes), 0)}` +
      ` · GPS full ${f1(md((d) => d.full) == null ? null : md((d) => d.full) / 60, 0)} min · ${f1(md((d) => d.bytes) == null ? null : md((d) => d.bytes) / 1048576)} MB` +
      ` · mobile ${f1(md((d) => d.mobile) == null ? null : md((d) => d.mobile) / 1048576)} MB · CPU ${f1(md((d) => d.cpu) == null ? null : md((d) => d.cpu) / 60)} min` +
      ` · behind ${f1(md((d) => d.behind) == null ? null : md((d) => d.behind) / 60, 0)} min`);
  }
  lines.push("Watches, medians:");
  for (const [k, ws] of group(data.watches, (w) => `${w.platform} ${w.version} · ${w.kind}`)) {
    const md = (f) => median(ws.map(f));
    lines.push(`  ${k} · ${ws.length} · ${f1(md((w) => w.seconds / 60), 0)} min · full GPS ${f1(md((w) => (w.seconds > 0 ? w.full / w.seconds : null)) == null ? null : md((w) => (w.seconds > 0 ? w.full / w.seconds : null)) * 100, 0)}%` +
      ` · ${f1(md((w) => (w.seconds >= 60 && w.requests != null ? w.requests / (w.seconds / 60) : null)), 2)} requests/min`);
  }
  lines.push("Per install, two versions or more (rides' medians):");
  for (const [n, rs] of group(data.rides, (r) => r.install)) {
    const per = group(rs, (r) => `${r.platform} ${r.version}`).map(([k, l]) => [k, l.map((r) => rates(r, min)).filter(Boolean)]).filter(([, l]) => l.length);
    if (per.length < 2) continue;
    lines.push(`  install ${n}: ` + per.map(([k, l]) => `${k} ${l.length}× ${f1(median(l.map((r) => r.perHour)))} %/h, best ${f1(median(l.map((r) => r.bestShare)) == null ? null : median(l.map((r) => r.bestShare)) * 100, 0)}%`).join(" → "));
  }
  return lines;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const argv = process.argv.slice(2);
  const i = argv.indexOf("--min");
  const min = i >= 0 ? Number(argv[i + 1]) : 20;
  const input = argv.find((a, j) => !a.startsWith("--") && !(j > 0 && argv[j - 1] === "--min"));
  if (!input) { console.error("usage: node tools/power/compare.mjs logs.txt [--min 20]"); process.exit(2); }
  console.log(tables(read(fs.readFileSync(input, "utf8")), min).join("\n"));
}
