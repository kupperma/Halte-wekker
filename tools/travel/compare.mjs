#!/usr/bin/env node
// tools/travel/compare.mjs: diff the scenario runners' canonical frames (VECTORS-PLAN 4.2 rule 5, 7.1, 8).
//
//   node tools/travel/compare.mjs <iosOutDir> <androidOutDir>
//       Both dirs hold <scenario id>.<mode>.jsonl (one canonical frame per event: sorted keys, nulls left out, whole
//       seconds and metres). Prints every file that is on one side only and, per differing file, the first differing
//       event with the frame paths that differ. Exit 1 on any difference: iOS and Android must give the same frames.
//   node tools/travel/compare.mjs --legacy <outDir>
//       Pairs <id>.legacy.jsonl (the old rule, run by the field replay beside the new one) with <id>.normal.jsonl and
//       prints where they part. Informational: exit 0.
//   Add --all to print every differing event, not only the first per file.
// Node 18+, no dependencies.
import fs from "node:fs";
import path from "node:path";

const args = process.argv.slice(2);
const all = args.includes("--all");
const legacy = args.includes("--legacy");
const dirs = args.filter((a) => !a.startsWith("--"));
if ((legacy && dirs.length !== 1) || (!legacy && dirs.length !== 2)) {
  console.log("usage: compare.mjs <iosOutDir> <androidOutDir> [--all] | compare.mjs --legacy <outDir> [--all]");
  process.exit(2);
}

const lines = (p) => fs.readFileSync(p, "utf8").split("\n").filter((l) => l.length > 0);
const list = (d) => (fs.existsSync(d) ? fs.readdirSync(d).filter((f) => f.endsWith(".jsonl")).sort() : []);

/** Leaf paths of a JSON value: {"a.b[0].c": value}. */
function leaves(x, at = "", out = {}) {
  if (Array.isArray(x)) {
    if (x.length === 0) out[at] = "[]";
    x.forEach((y, i) => leaves(y, `${at}[${i}]`, out));
  } else if (x !== null && typeof x === "object") {
    const ks = Object.keys(x);
    if (ks.length === 0) out[at] = "{}";
    for (const k of ks.sort()) leaves(x[k], at ? `${at}.${k}` : k, out);
  } else out[at] = x;
  return out;
}

/** The differing paths of two frame lines, "path: a | b" each. */
function diffPaths(a, b) {
  let x, y;
  try { x = leaves(JSON.parse(a)); y = leaves(JSON.parse(b)); } catch { return ["(not JSON)"]; }
  const keys = [...new Set([...Object.keys(x), ...Object.keys(y)])].sort();
  return keys.filter((k) => JSON.stringify(x[k]) !== JSON.stringify(y[k]))
    .map((k) => `${k || "(frame)"}: ${k in x ? JSON.stringify(x[k]) : "—"} | ${k in y ? JSON.stringify(y[k]) : "—"}`);
}

/** Compares two jsonl files; returns the report lines (empty when equal). */
function compare(name, pa, pb, la, lb) {
  const A = lines(pa), B = lines(pb);
  const out = [];
  const n = Math.max(A.length, B.length);
  for (let i = 0; i < n; i++) {
    if (A[i] === B[i]) continue;
    if (A[i] === undefined || B[i] === undefined) {
      out.push(`${name} event ${i}: only in ${A[i] === undefined ? lb : la} (${A.length} vs ${B.length} events)`);
      break;
    }
    out.push(`${name} event ${i}:`);
    for (const d of diffPaths(A[i], B[i])) out.push(`    ${d}`);
    if (!all) break;
  }
  return out;
}

if (legacy) {
  const d = dirs[0];
  const files = list(d).filter((f) => f.endsWith(".legacy.jsonl"));
  if (!files.length) console.log(`compare: no *.legacy.jsonl in ${d}`);
  for (const f of files) {
    const id = f.replace(/\.legacy\.jsonl$/, "");
    const normal = path.join(d, `${id}.normal.jsonl`);
    if (!fs.existsSync(normal)) { console.log(`${id}: no ${id}.normal.jsonl`); continue; }
    const rep = compare(id, path.join(d, f), normal, "legacy", "new");
    console.log(rep.length ? rep.join("\n") : `${id}: legacy and new agree`);
  }
  console.log("(legacy | new)");
  process.exit(0);
}

const [ia, ib] = dirs;
const A = new Set(list(ia)), B = new Set(list(ib));
let differ = 0;
for (const f of [...new Set([...A, ...B])].sort()) {
  if (!A.has(f) || !B.has(f)) { console.log(`${f}: only in ${A.has(f) ? ia : ib}`); differ++; continue; }
  const rep = compare(f.replace(/\.jsonl$/, ""), path.join(ia, f), path.join(ib, f), ia, ib);
  if (rep.length) { differ++; console.log(rep.join("\n")); }
}
console.log(differ ? `compare: ${differ} file(s) differ (${ia} | ${ib})` : `compare: ${A.size} file(s) identical`);
process.exit(differ ? 1 : 0);
