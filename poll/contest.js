// Magazine vote: the contest object's logic. Plain JS over a Durable Object-like ctx so Node tests can fake it.
import { DEFAULTS, cleanSettings, checkBallot, Tally, columns, toCSV } from "./model.js";

const KEEP_MS = 5_184_000_000; // ballots live 60 days after the last accepted vote
const HOUR_MS = 3_600_000;
const BROADCAST_GAP_MS = 1000;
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
    this.socketPair = opts.socketPair || (() => Object.values(new WebSocketPair()));
    this.upgradeResponse = opts.upgradeResponse || ((client) => new Response(null, { status: 101, webSocket: client }));
    const pair = opts.autoResponse || ((request, response) => new WebSocketRequestResponsePair(request, response));
    // Heartbeat: pages send "ping" every 30 s of quiet; the runtime answers "pong" itself, without waking the object.
    if (typeof ctx.setWebSocketAutoResponse === "function") ctx.setWebSocketAutoResponse(pair("ping", "pong"));
    this.lastBroadcast = -Infinity;
    this.timerPending = false;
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

  // Called after every change: broadcast now, or once at the end of the 1000 ms gap.
  changed() {
    if (this.timerPending) return;
    const wait = this.lastBroadcast + BROADCAST_GAP_MS - this.now();
    if (wait <= 0) return this.broadcast();
    this.timerPending = true;
    this.setTimer(() => {
      this.timerPending = false;
      this.broadcast();
    }, wait);
  }

  broadcast() {
    this.lastBroadcast = this.now();
    const sockets = this.ctx.getWebSockets();
    if (!sockets.length) return;
    const pub = JSON.stringify(this.publicState());
    let full = null;
    for (const ws of sockets) {
      try {
        const a = ws.deserializeAttachment();
        if (a && a.host) full = full || JSON.stringify(this.hostState());
        ws.send(a && a.host ? full : pub);
      } catch { /* a dead socket must not stop the others */ }
    }
  }

  async webSocketMessage(ws, message) {
    if (typeof message !== "string") return;
    if (message === "ping") { // only when the runtime did not answer it already
      try { ws.send("pong"); } catch { /* gone */ }
      return;
    }
    let m;
    try { m = JSON.parse(message); } catch { return; }
    if (!m || m.type !== "host") return;
    if (await this.keyOk(typeof m.key === "string" ? m.key : "")) {
      ws.serializeAttachment({ host: true });
      try { ws.send(JSON.stringify(this.hostState())); } catch { /* gone */ }
    } else {
      ws.close(4001, "unauthorized");
    }
  }

  webSocketClose(ws) {
    try { ws.close(1000, "bye"); } catch { /* already closed */ }
  }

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
    if (path === "/api/live" && method === "GET") {
      if (request.headers.get("Upgrade") !== "websocket") return fail("expected_websocket", 426);
      const [client, server] = this.socketPair();
      this.ctx.acceptWebSocket(server);
      server.serializeAttachment({ host: false });
      server.send(JSON.stringify(this.publicState()));
      return this.upgradeResponse(client);
    }
    if (path.startsWith("/api/host/")) {
      const denied = await this.auth(request);
      if (denied) return denied;
      return this.host(path, method, request);
    }
    return fail("not_found", 404);
  }

  // Constant-time comparison of a presented key with HOST_KEY (hashes first, so lengths match).
  async keyOk(presented) {
    const key = this.env && this.env.HOST_KEY;
    if (!key) return false;
    const [a, b] = await Promise.all([sha256(presented), sha256(key)]);
    const x = new Uint8Array(a), y = new Uint8Array(b);
    let diff = 0;
    for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
    return diff === 0;
  }

  async auth(request) {
    if (!(this.env && this.env.HOST_KEY)) return fail("not_configured", 503);
    const m = /^Bearer (.*)$/.exec(request.headers.get("Authorization") || "");
    return m && (await this.keyOk(m[1])) ? null : fail("unauthorized", 401);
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
