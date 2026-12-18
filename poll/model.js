// Magazine vote: the pure rules. No storage, no network, no clock; ContestCore (contest.js) wraps these.

export const LIMITS = {
  title: 80,
  maxCategories: 5,
  category: 40,
  minMagazines: 2,
  maxMagazines: 200,
  name: 60,
};

export const DEFAULTS = {
  title: "Best magazine",
  categories: ["Category 1", "Category 2", "Category 3"],
  magazines: 37,
  names: [],
  askOwn: true,
};

const VOTER = /^[A-Za-z0-9_-]{22}$/;

const bad = (field) => ({ error: "bad_settings", field });
const isInt = (n) => typeof n === "number" && Number.isInteger(n);

// Validates host settings. Returns {settings} (trimmed, names padded or cut to `magazines`) or {error, field}.
export function cleanSettings(input) {
  if (!input || typeof input !== "object" || Array.isArray(input)) return bad("");
  const title = typeof input.title === "string" ? input.title.trim() : "";
  if (title.length < 1 || title.length > LIMITS.title) return bad("title");

  const cats = input.categories;
  if (!Array.isArray(cats) || cats.length < 1 || cats.length > LIMITS.maxCategories) return bad("categories");
  const categories = [];
  for (const c of cats) {
    const t = typeof c === "string" ? c.trim() : "";
    if (t.length < 1 || t.length > LIMITS.category) return bad("categories");
    categories.push(t);
  }

  const magazines = input.magazines;
  if (!isInt(magazines) || magazines < LIMITS.minMagazines || magazines > LIMITS.maxMagazines) return bad("magazines");

  // names: an array, or one string with a name per line. Lines past `magazines` are dropped.
  let raw = input.names === undefined ? [] : input.names;
  if (typeof raw === "string") raw = raw.split(/\r\n|\r|\n/);
  if (!Array.isArray(raw)) return bad("names");
  const names = [];
  for (let i = 0; i < magazines; i++) {
    const v = raw[i];
    if (v === undefined || v === null) { names.push(""); continue; }
    if (typeof v !== "string") return bad("names");
    const t = v.trim();
    if (t.length > LIMITS.name) return bad("names");
    names.push(t);
  }

  const askOwn = input.askOwn === undefined ? true : input.askOwn;
  if (typeof askOwn !== "boolean") return bad("askOwn");

  return { settings: { title, categories, magazines, names, askOwn } };
}

// Validates a vote body against the current settings. Returns {picks} or {error}.
export function checkBallot(body, settings) {
  if (!body || typeof body !== "object" || Array.isArray(body)) return { error: "bad_request" };
  if (typeof body.voter !== "string" || !VOTER.test(body.voter)) return { error: "bad_voter" };
  const n = settings.magazines;
  const own = body.own;
  const hasOwn = settings.askOwn && own !== null && own !== undefined;
  if (hasOwn && !(isInt(own) && own >= 1 && own <= n)) return { error: "bad_own" };
  const picks = body.picks;
  if (!Array.isArray(picks) || picks.length !== settings.categories.length) return { error: "bad_pick" };
  for (const p of picks) if (!isInt(p) || p < 1 || p > n) return { error: "bad_pick" };
  if (hasOwn && picks.includes(own)) return { error: "own_pick" };
  return { picks: picks.slice() };
}

// Votes per magazine number, one Map per category index. Never bounded by the current settings.
export class Tally {
  constructor() { this.cats = []; }
  add(picks) { this._step(picks, 1); }
  remove(picks) { this._step(picks, -1); }
  clear() { this.cats = []; }
  count(cat, number) { return (this.cats[cat] && this.cats[cat].get(number)) || 0; }
  _step(picks, d) {
    picks.forEach((number, cat) => {
      const m = (this.cats[cat] ||= new Map());
      const v = (m.get(number) || 0) + d;
      if (v > 0) m.set(number, v); else m.delete(number);
    });
  }
}

// Votes desc, then number asc. rank = 1 + magazines with strictly more votes; tie when another shares the votes.
export function rankRows(entries, names) {
  const sorted = entries.slice().sort((a, b) => b.votes - a.votes || a.number - b.number);
  const per = new Map();
  for (const e of sorted) per.set(e.votes, (per.get(e.votes) || 0) + 1);
  let above = 0;
  const out = [];
  for (let i = 0; i < sorted.length; i++) {
    const e = sorted[i];
    if (i > 0 && sorted[i - 1].votes !== e.votes) above = i;
    out.push({
      rank: 1 + above,
      tie: per.get(e.votes) > 1,
      number: e.number,
      name: (names && names[e.number - 1]) || "",
      votes: e.votes,
    });
  }
  return out;
}

// Overall first, then one column per category. top: 5 is the public view (votes > 0, at most 5); Infinity lists all.
export function columns(tally, settings, { top }) {
  const n = settings.magazines;
  const cats = settings.categories.length;
  const sets = [{ key: "overall", title: "Overall", votes: (num) => {
    let s = 0;
    for (let c = 0; c < cats; c++) s += tally.count(c, num);
    return s;
  } }];
  settings.categories.forEach((title, c) => sets.push({ key: "c" + c, title, votes: (num) => tally.count(c, num) }));
  return sets.map((s) => {
    const entries = [];
    for (let num = 1; num <= n; num++) entries.push({ number: num, votes: s.votes(num) });
    let rows = rankRows(entries, settings.names);
    if (top !== Infinity) rows = rows.filter((r) => r.votes > 0).slice(0, top);
    return { key: s.key, title: s.title, rows };
  });
}

function field(v) {
  let s = String(v);
  if (/^[=+\-@]/.test(s)) s = "'" + s;
  return /[",\r\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
}

// Totals only. Category columns in order, then Overall.
export function toCSV(cols) {
  const ordered = cols.filter((c) => c.key !== "overall").concat(cols.filter((c) => c.key === "overall"));
  const lines = ["category,rank,number,name,votes"];
  for (const c of ordered) {
    for (const r of c.rows) {
      lines.push([field(c.title), (r.tie ? "=" : "") + r.rank, r.number, field(r.name), r.votes].join(","));
    }
  }
  return lines.join("\r\n") + "\r\n";
}
