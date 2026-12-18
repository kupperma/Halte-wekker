import assert from "node:assert/strict";
import { DEFAULTS, LIMITS, cleanSettings, checkBallot, Tally, rankRows, columns, toCSV } from "./model.js";

let failed = 0;
async function test(name, fn) {
  try {
    await fn();
    console.log("ok   " + name);
  } catch (e) {
    failed++;
    console.log("FAIL " + name + "\n" + (e && e.stack || e));
    process.exitCode = 1;
  }
}

const voter = "a".repeat(22);

// ---- model: settings
test("cleanSettings keeps the defaults (names padded) and is idempotent", () => {
  const once = cleanSettings(DEFAULTS);
  assert.deepEqual({ ...once.settings, names: [] }, DEFAULTS);
  assert.equal(once.settings.names.length, 37);
  assert.deepEqual(cleanSettings(once.settings), once);
  assert.equal(DEFAULTS.magazines, 37);
  assert.equal(DEFAULTS.title, "Best magazine");
  assert.deepEqual(DEFAULTS.categories, ["Category 1", "Category 2", "Category 3"]);
  assert.equal(LIMITS.maxMagazines, 200);
});
test("cleanSettings rejects bad values and names the field", () => {
  assert.deepEqual(cleanSettings({ ...DEFAULTS, magazines: 1 }), { error: "bad_settings", field: "magazines" });
  assert.deepEqual(cleanSettings({ ...DEFAULTS, magazines: 201 }), { error: "bad_settings", field: "magazines" });
  assert.deepEqual(cleanSettings({ ...DEFAULTS, magazines: 2.5 }), { error: "bad_settings", field: "magazines" });
  assert.equal(cleanSettings({ ...DEFAULTS, categories: ["a", "b", "c", "d", "e", "f"] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, categories: [] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, categories: ["x".repeat(41)] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, categories: ["  "] }).field, "categories");
  assert.equal(cleanSettings({ ...DEFAULTS, title: "x".repeat(81) }).field, "title");
  assert.equal(cleanSettings({ ...DEFAULTS, title: "   " }).field, "title");
  assert.equal(cleanSettings({ ...DEFAULTS, names: ["x".repeat(61)] }).field, "names");
  assert.equal(cleanSettings(null).error, "bad_settings");
});
test("cleanSettings trims strings", () => {
  const r = cleanSettings({ ...DEFAULTS, title: "  Hi  ", categories: [" A ", "B"], names: [" x "] });
  assert.equal(r.settings.title, "Hi");
  assert.deepEqual(r.settings.categories, ["A", "B"]);
  assert.equal(r.settings.names[0], "x");
});
test("cleanSettings cuts and pads names to the magazine count", () => {
  const long = Array.from({ length: 38 }, (_, i) => "n" + i);
  const cut = cleanSettings({ ...DEFAULTS, names: long });
  assert.equal(cut.settings.names.length, 37);
  assert.equal(cut.settings.names[36], "n36");
  const padded = cleanSettings({ ...DEFAULTS, names: ["a", "b"] });
  assert.equal(padded.settings.names.length, 37);
  assert.equal(padded.settings.names[1], "b");
  assert.equal(padded.settings.names[2], "");
  const fromText = cleanSettings({ ...DEFAULTS, names: "a\nb\r\nc" });
  assert.deepEqual(fromText.settings.names.slice(0, 3), ["a", "b", "c"]);
});

// ---- model: ballots
test("checkBallot accepts a valid ballot", () => {
  assert.deepEqual(checkBallot({ voter, own: 4, picks: [1, 2, 3] }, DEFAULTS), { picks: [1, 2, 3] });
});
test("checkBallot rejects bad voter, picks and own", () => {
  assert.equal(checkBallot({ voter: "a".repeat(21), own: 4, picks: [1, 2, 3] }, DEFAULTS).error, "bad_voter");
  assert.equal(checkBallot({ voter, own: 4, picks: [1, 2] }, DEFAULTS).error, "bad_pick");
  for (const bad of [38, 0, 1.5]) {
    assert.equal(checkBallot({ voter, own: 4, picks: [1, 2, bad] }, DEFAULTS).error, "bad_pick");
  }
  assert.equal(checkBallot({ voter, own: 38, picks: [1, 2, 3] }, DEFAULTS).error, "bad_own");
  assert.equal(checkBallot(null, DEFAULTS).error, "bad_request");
});
test("checkBallot refuses voting for your own magazine unless askOwn is off", () => {
  assert.equal(checkBallot({ voter, own: 4, picks: [1, 4, 3] }, DEFAULTS).error, "own_pick");
  assert.deepEqual(checkBallot({ voter, own: 4, picks: [1, 4, 3] }, { ...DEFAULTS, askOwn: false }), { picks: [1, 4, 3] });
  assert.deepEqual(checkBallot({ voter, own: 38, picks: [1, 2, 3] }, { ...DEFAULTS, askOwn: false }), { picks: [1, 2, 3] });
});
test("checkBallot allows 'I didn't make one' (own null)", () => {
  assert.deepEqual(checkBallot({ voter, own: null, picks: [1, 2, 3] }, DEFAULTS), { picks: [1, 2, 3] });
});

// ---- model: ranking and tallies
test("rankRows ranks by votes then number, ties share a rank", () => {
  const rows = rankRows([{ number: 7, votes: 1 }, { number: 30, votes: 5 }, { number: 4, votes: 5 }, { number: 12, votes: 9 }], []);
  assert.deepEqual(rows.map((r) => r.number), [12, 4, 30, 7]);
  assert.deepEqual(rows.map((r) => r.rank), [1, 2, 2, 4]);
  assert.deepEqual(rows.map((r) => r.tie), [false, true, true, false]);
});
test("rankRows attaches names", () => {
  const rows = rankRows([{ number: 2, votes: 1 }, { number: 1, votes: 0 }], ["One", "Two"]);
  assert.equal(rows[0].name, "Two");
  assert.equal(rows[1].name, "One");
});
test("Tally add/remove/clear/count", () => {
  const t = new Tally();
  t.add([1, 2, 3]); t.add([1, 5, 3]);
  assert.equal(t.count(0, 1), 2);
  assert.equal(t.count(1, 2), 1);
  assert.equal(t.count(2, 9), 0);
  t.remove([1, 2, 3]);
  assert.equal(t.count(0, 1), 1);
  assert.equal(t.count(1, 2), 0);
  t.clear();
  assert.equal(t.count(0, 1), 0);
});
function tallyOf(...ballots) { const t = new Tally(); for (const b of ballots) t.add(b); return t; }
test("columns: Overall first, then categories, sums over categories", () => {
  const cols = columns(tallyOf([12, 12, 23], [12, 7, 23]), DEFAULTS, { top: Infinity });
  assert.deepEqual(cols.map((c) => c.key), ["overall", "c0", "c1", "c2"]);
  assert.equal(cols[0].title, "Overall");
  assert.equal(cols[1].title, "Category 1");
  const o = cols[0].rows;
  assert.equal(o[0].number, 12); assert.equal(o[0].votes, 3);
  assert.equal(o[1].number, 23); assert.equal(o[1].votes, 2);
  assert.equal(o[2].number, 7); assert.equal(o[2].votes, 1);
});
test("columns ignore picks outside the current settings", () => {
  const small = { ...DEFAULTS, magazines: 10 };
  const cols = columns(tallyOf([12, 3, 3]), small, { top: Infinity });
  for (const c of cols) assert.ok(!c.rows.some((r) => r.number === 12));
  assert.equal(cols[0].rows.length, 10);
  const two = { ...DEFAULTS, categories: ["A", "B"] };
  const c2 = columns(tallyOf([1, 2, 5], [1, 2, 5]), two, { top: Infinity });
  assert.equal(c2.length, 3);
  assert.equal(c2[0].rows.find((r) => r.number === 5).votes, 0);
  assert.equal(c2[0].rows.find((r) => r.number === 1).votes, 2);
});
test("columns public view: top 5 with votes, empty when none", () => {
  const t = tallyOf([1, 1, 1], [2, 2, 2], [3, 3, 3], [4, 4, 4], [5, 5, 5], [6, 6, 6], [7, 7, 7]);
  const cols = columns(t, DEFAULTS, { top: 5 });
  assert.equal(cols[1].rows.length, 5);
  assert.deepEqual(cols[1].rows.map((r) => r.number), [1, 2, 3, 4, 5]);
  assert.ok(cols[1].rows.every((r) => r.rank === 1 && r.tie)); // all tied on 1 vote
  assert.deepEqual(columns(new Tally(), DEFAULTS, { top: 5 }).map((c) => c.rows), [[], [], [], []]);
});
test("columns full view lists every magazine with zeros", () => {
  const cols = columns(new Tally(), DEFAULTS, { top: Infinity });
  for (const c of cols) assert.equal(c.rows.length, 37);
  assert.equal(cols[1].rows[0].votes, 0);
});

// ---- model: CSV
test("toCSV order, header, ranks, line endings", () => {
  const settings = { ...DEFAULTS, categories: ["A", "B"], magazines: 3 };
  const cols = columns(tallyOf([1, 1], [2, 1], [3, 3]), settings, { top: Infinity });
  const lines = toCSV(cols).split("\r\n");
  assert.equal(lines[0], "category,rank,number,name,votes");
  assert.equal(lines.at(-1), "");
  assert.ok(lines[1].startsWith("A,"));
  assert.ok(lines.findIndex((l) => l.startsWith("Overall,")) > lines.findIndex((l) => l.startsWith("B,")));
  assert.ok(lines.includes("A,=2,2,,1") || lines.includes("A,=1,1,,1"));
  assert.ok(!toCSV(cols).includes("\n\n"));
});
test("toCSV escapes names and neutralises formulas", () => {
  const settings = { ...DEFAULTS, categories: ["A"], magazines: 2, names: ["=SUM(A1)", '"Mag", & Co'] };
  const csv = toCSV(columns(tallyOf([1], [2]), settings, { top: Infinity }));
  assert.ok(csv.includes("'=SUM(A1)"));
  assert.ok(csv.includes('"""Mag"", & Co"'));
  for (const c of ["+", "-", "@"]) {
    const s = { ...settings, names: [c + "x", "y"] };
    assert.ok(toCSV(columns(tallyOf([1]), s, { top: Infinity })).includes("'" + c + "x"));
  }
});

if (failed) console.log(failed + " failed");
