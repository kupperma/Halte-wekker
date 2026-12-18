// Magazine vote: the contest object's logic. Plain JS over a Durable Object-like ctx so Node tests can fake it.
import { DEFAULTS, cleanSettings, checkBallot, Tally, columns, toCSV } from "./model.js";

const KEEP_MS = 5_184_000_000; // ballots live 60 days after the last accepted vote
const HOUR_MS = 3_600_000;
const MAX_BALLOTS = 5000;
const MAX_NEW_PER_HOUR = 600;
const MAX_VOTE_BYTES = 2048;
const MAX_SETTINGS_BYTES = 16384;
const enc = new TextEncoder();

const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
const sha256 = (text) => crypto.subtle.digest("SHA-256", enc.encode(text));

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}
const fail = (error, status, extra) => json({ error, ...extra }, status);

export class ContestCore {
  constructor(ctx, env, opts = {}) {
    this.ctx = ctx;
    this.env = env;
    this.now = opts.now || Date.now;
    this.setTimer = opts.setTimer || ((fn, ms) => setTimeout(fn, ms));
    this.settings = { ...DEFAULTS, ...cleanSettings(DEFAULTS).settings, open: true, showResults: true };
    this.ballots = new Map(); // voter -> {picks, at}
    this.tally = new Tally();
    this.flood = new Map(); // hash -> {n, since}
    this.salt = crypto.randomUUID();
    this.ready = ctx.blockConcurrencyWhile(() => this.load());
  }

  async load() {
    const s = await this.ctx.storage.get("settings");
    if (s) this.settings = s;
    const all = await this.ctx.storage.list({ prefix: "b:" });
    for (const [k, v] of all) {
      this.ballots.set(k.slice(2), v);
      this.tally.add(v.picks);
    }
  }

  // Hook for Task 3 (broadcast). Called after every change.
  changed() {}

  state(host) {
    const s = this.settings;
    const base = {
      type: "state",
      title: s.title,
      categories: s.categories,
      magazines: s.magazines,
      names: s.names,
      askOwn: s.askOwn,
      open: s.open,
      showResults: s.showResults,
      voters: this.ballots.size,
    };
    if (host) return { ...base, host: true, results: { columns: columns(this.tally, s, { top: Infinity }) } };
    return { ...base, results: s.showResults ? { columns: columns(this.tally, s, { top: 5 }) } : null };
  }
  publicState() { return this.state(false); }
  hostState() { return this.state(true); }

  async fetch(request) {
    await this.ready;
    const url = new URL(request.url);
    const path = url.pathname;
    const method = request.method;
    if (path === "/api/state" && method === "GET") return json(this.publicState());
    if (path === "/api/ballot" && method === "GET") {
      const b = this.ballots.get(url.searchParams.get("voter") || "");
      return json({ picks: b ? b.picks : null });
    }
    if (path === "/api/vote" && method === "POST") return this.vote(request);
    if (path.startsWith("/api/host/")) {
      const denied = await this.auth(request);
      if (denied) return denied;
      return this.host(path, method, request);
    }
    return fail("not_found", 404);
  }

  async auth(request) {
    const key = this.env && this.env.HOST_KEY;
    if (!key) return fail("not_configured", 503);
    const m = /^Bearer (.*)$/.exec(request.headers.get("Authorization") || "");
    const [a, b] = await Promise.all([sha256(m ? m[1] : ""), sha256(key)]);
    const x = new Uint8Array(a), y = new Uint8Array(b);
    let diff = 0;
    for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
    return m && diff === 0 ? null : fail("unauthorized", 401);
  }

  async readJson(request, limit) {
    const text = await request.text();
    if (enc.encode(text).length > limit) return { res: fail("too_big", 413) };
    try { return { body: JSON.parse(text) }; } catch { return { res: fail("bad_request", 400) }; }
  }

  async vote(request) {
    const r = await this.readJson(request, MAX_VOTE_BYTES);
    if (r.res) return r.res;
    const checked = checkBallot(r.body, this.settings);
    if (checked.error) return fail(checked.error, 400);
    if (!this.settings.open) return fail("closed", 409);
    const voter = r.body.voter;
    const old = this.ballots.get(voter);
    if (!old) {
      if (this.ballots.size >= MAX_BALLOTS) return fail("full", 409);
      if (!(await this.floodOk(request.headers.get("CF-Connecting-IP") || "local"))) return fail("slow_down", 429);
    }
    // Everything from here to the first await is synchronous, so two sends at once cannot both count.
    const cur = this.ballots.get(voter);
    if (cur) this.tally.remove(cur.picks);
    const ballot = { picks: checked.picks, at: this.now() };
    this.tally.add(ballot.picks);
    this.ballots.set(voter, ballot);
    this.changed();
    await this.ctx.storage.put("b:" + voter, ballot);
    await this.ctx.storage.setAlarm(this.now() + KEEP_MS);
    return json({ ok: true, voters: this.ballots.size });
  }

  // Counts one new voter code for this address; false once past the hourly limit.
  async floodOk(address) {
    const h = hex(await sha256(this.salt + address));
    const now = this.now();
    let e = this.flood.get(h);
    if (!e || now - e.since >= HOUR_MS) { e = { n: 0, since: now }; this.flood.set(h, e); }
    if (e.n >= MAX_NEW_PER_HOUR) return false;
    e.n++;
    return true;
  }

  async saveSettings() {
    await this.ctx.storage.put("settings", this.settings);
    this.changed();
  }

  async host(path, method, request) {
    if (path === "/api/host/state" && method === "GET") return json(this.hostState());
    if (path === "/api/host/export.csv" && method === "GET") {
      return new Response(toCSV(columns(this.tally, this.settings, { top: Infinity })), {
        headers: {
          "Content-Type": "text/csv; charset=utf-8",
          "Content-Disposition": 'attachment; filename="magazine-vote-results.csv"',
          "Cache-Control": "no-store",
        },
      });
    }
    if (method !== "POST") return fail("not_found", 404);
    const r = await this.readJson(request, MAX_SETTINGS_BYTES);
    if (r.res) return r.res;
    const body = r.body && typeof r.body === "object" ? r.body : {};
    if (path === "/api/host/settings") {
      const c = cleanSettings(r.body);
      if (c.error) return fail("bad_settings", 400, { field: c.field });
      this.settings = { ...c.settings, open: this.settings.open, showResults: this.settings.showResults };
      await this.saveSettings();
      return json({ ok: true, state: this.hostState() });
    }
    if (path === "/api/host/voting") {
      if (typeof body.open !== "boolean") return fail("bad_request", 400);
      this.settings = { ...this.settings, open: body.open };
      await this.saveSettings();
      return json({ ok: true, state: this.hostState() });
    }
    if (path === "/api/host/results") {
      if (typeof body.show !== "boolean") return fail("bad_request", 400);
      this.settings = { ...this.settings, showResults: body.show };
      await this.saveSettings();
      return json({ ok: true, state: this.hostState() });
    }
    if (path === "/api/host/clear") {
      if (body.confirm !== "CLEAR") return fail("bad_request", 400);
      await this.clearBallots();
      return json({ ok: true, state: this.hostState() });
    }
    return fail("not_found", 404);
  }

  async clearBallots() {
    const keys = [...this.ballots.keys()].map((v) => "b:" + v);
    this.ballots.clear();
    this.tally.clear();
    this.changed();
    for (let i = 0; i < keys.length; i += 128) await this.ctx.storage.delete(keys.slice(i, i + 128));
    await this.ctx.storage.deleteAlarm();
  }

  async alarm() {
    await this.ready;
    await this.clearBallots();
  }
}
