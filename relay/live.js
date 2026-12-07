// Haltewekker live links (0.30): a web page with your trip's live times for someone without the app (a parent).
//
// The phone makes a link   https://<relay>/live/<token>#k=<key>   (0.30 made "#<key>": the page reads both)
//   secret = 32 random bytes (only the phone has it: it lets it write);  key = 32 more random bytes (AES-256-GCM)
//   token  = base64url(first 16 bytes of SHA-256("hw-live-token-v1" + secret))  (22 characters)
// and, on the ride's network tick, posts the trip's state locked with the key:
//   data = 0x01 | nonce (12) | AES-256-GCM ciphertext | tag (16), AAD "hw-live-v1\n" + token
// The key is only in the link's fragment (after the #), which a browser never sends: the relay holds only locked
// bytes it can't read, and forgets everything when the link ends. Nothing here logs a token, a secret or the data.
//
// (relay 2026-11-27) Messages back: whoever has the link (the page, or an app that opened it) can send the sharer a
// short message, locked with the same key (AAD "hw-live-msg-v1\n" + token); the sharer's phone reads them with its
// secret, says which it has seen, and may answer (AAD "hw-live-reply-v1\n" + token), which every page shows. The relay
// only ever holds locked bytes, and drops them all when the link ends.
//
// Routes:
//   POST /live/v1/put  {"secret": b64url(32), "data": b64url(≤ 16 KB), "until": unix s}  -> {"ok":true,"token","exp","mseq"}
//                      the first put makes the link (at most 20 new links an hour per network address, hashed);
//                      it ends at `until`, never later than 4 hours after it was made; a later put may move `until`
//                      within that. Puts at least 5 s apart, at most 240 an hour per link. 410 "ended" once ended.
//                      `mseq`: the newest message's number (0: none), so the phone only asks its inbox when there's one.
//   POST /live/v1/beat {"secret","until"}       -> {"ok":true,"exp","mseq"} (2026-11-30) the phone is still there and its
//                      trip is as last put: `hb` moves on, `until` as a put's; no data. Same gap and hourly count as a
//                      put. 404 "gone" (no link yet: put first), 410 "ended".
//   POST /live/v1/end  {"secret"}                -> {"ok":true}: the data and the messages go at once, the page says it ended
//   GET  /live/v1/get?t=<token>                  -> {"data","at","exp"[,"hb"][,"mseq","seen"][,"replies"]} | 410 {"error":"ended"}
//                                                (hb: the last heartbeat, when newer than the last put)
//                                                | 404 {"error":"gone"}   (seen: the newest message the phone has seen)
//   POST /live/v1/msg?t=<token>  {"data": b64url(≤ 2 KB, first byte 1)}  -> {"ok":true,"seq","at"}
//                      only while the link is live; at most 50 a link, one per 10 s and 20 an hour per network address
//                      (hashed) and link: 429 "slow_down" / "full"; 410 "ended", 404 "gone"
//   POST /live/v1/inbox {"secret","after": seq}  -> {"msgs":[{"seq","at","data"}],"mseq","seen"}  (the sharer's phone)
//   POST /live/v1/ack   {"secret","seq"}         -> {"ok":true,"seen"}: seen up to `seq` (the pages say "Seen")
//   POST /live/v1/reply {"secret","data": b64url(≤ 2 KB)} -> {"ok":true,"seq"}: the sharer's answer (the newest 10 kept)
//   POST|PUT /live/v1/face {"secret","data": b64url(≤ 24 KB, first byte 1)} -> {"ok":true,"etag"}: the sharer's picture
//                      (a JPEG locked with the link's key, AAD "hw-live-face-v1\n" + token); at most 20 an hour, 5 s apart
//   GET  /live/v1/face?t=<token>[&v=<n>]         -> the locked bytes (application/octet-stream, ETag, kept a day by the
//                                                browser: the page asks again with a new `v` when payload v2's `pic`
//                                                changes) | 404 {"error":"none"} | 410 "ended". Gone when the link ends.
//   GET  /live/v1/road?mode=&from=&to=[&at=][&line=]  (2026-11-30, road.js, routed by worker.js) a ride's real road
//   GET  /live/<token>                           the page (it reads the key from the fragment and decrypts there;
//                                                a key that worked is kept in that browser for that link until it ends)
//   GET  /live/app.js                            the page's script (same origin; the map's library comes pinned, with
//                                                its hash, from unpkg)
// One Durable Object per link (SQLite-backed, its key-value storage), named "t:<token>"; "ip:<hash>" counts new links.
import { APP_JS } from "./live-app.js";

const MAX_AGE = 4 * 3600;                 // a link lives at most this long after it was made
const MAX_DATA = 16384;                   // one state, decoded (0.30 apps send ≤ 4 KB; the whole trip, v2, more)
const MAX_BODY = 32 * 1024;               // one request
const MIN_GAP = 5;                        // seconds between two puts
const PUTS_PER_HOUR = 240;
const GETS_PER_MIN = 120;                 // per link, all viewers together
const NEW_PER_HOUR_PER_IP = 20;
const MAX_MSG = 2048;                     // one message, decoded
const MAX_MSGS = 50;                      // per link
const MSG_GAP = 10;                       // seconds between two messages from one network address to one link
const MSGS_PER_HOUR = 20;                 // per network address and link
const MAX_REPLIES = 10;                   // kept (the newest)
const REPLY_GAP = 5;
const OWNER_PER_MIN = 60;                 // inbox, ack and reply calls per link
const MAX_FACE = 24 * 1024;               // the sharer's picture, locked, decoded
const FACE_GAP = 5;
const FACES_PER_HOUR = 20;
const TOKEN = /^[A-Za-z0-9_-]{22}$/;
const B64URL = /^[A-Za-z0-9_-]*={0,2}$/;

const enc = new TextEncoder();
const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
const json = (o, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
const fail = (error, status) => json({ error }, status);

function b64urlDecode(s) {
  if (typeof s !== "string" || !B64URL.test(s)) return null;
  const t = s.replace(/-/g, "+").replace(/_/g, "/").replace(/=+$/, "");
  try {
    const bin = atob(t + "===".slice((t.length + 3) % 4));
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  } catch { return null; }
}
function b64urlEncode(bytes) {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/// The link's token for a secret (32 bytes).
export async function liveToken(secret) {
  const pre = enc.encode("hw-live-token-v1");
  const all = new Uint8Array(pre.length + secret.length);
  all.set(pre, 0); all.set(secret, pre.length);
  return b64urlEncode(new Uint8Array(await crypto.subtle.digest("SHA-256", all)).slice(0, 16));
}

const now = () => Math.floor(Date.now() / 1000);

async function ipKey(request) {
  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  return hex(await crypto.subtle.digest("SHA-256", enc.encode("hw-live-ip-v1:" + ip))).slice(0, 32);
}

async function body(request, max = MAX_BODY) {
  if (Number(request.headers.get("Content-Length") || "0") > max) return { error: fail("too_big", 413) };
  const raw = await request.arrayBuffer();
  if (raw.byteLength > max) return { error: fail("too_big", 413) };
  let input;
  try { input = JSON.parse(new TextDecoder().decode(raw)); } catch { return { error: fail("bad_json", 400) }; }
  if (typeof input !== "object" || input === null || Array.isArray(input)) return { error: fail("bad_json", 400) };
  return { input };
}

const sealed = (d, max) => !!d && d.length >= 1 + 12 + 16 && d.length <= max && d[0] === 1;

/// The Worker's part: the shape of a request, then the link's own Durable Object.
export async function live(request, env, url) {
  const path = url.pathname;
  if (path === "/live/app.js") {
    if (request.method !== "GET" && request.method !== "HEAD") return fail("method", 405);
    return new Response(APP_JS, { headers: { "Content-Type": "text/javascript; charset=utf-8", "Cache-Control": "max-age=300",
      "X-Content-Type-Options": "nosniff" } });
  }
  if (path === "/live/v1/get") {
    if (request.method !== "GET") return fail("method", 405);
    const t = url.searchParams.get("t") || "";
    if (!TOKEN.test(t)) return fail("bad_token", 400);
    if (!env.LIVE) return fail("no_storage", 503);
    return link(env, t).fetch("https://do/get", { method: "POST" });
  }
  if (path === "/live/v1/msg") {
    if (request.method !== "POST") return fail("method", 405);
    const t = url.searchParams.get("t") || "";
    if (!TOKEN.test(t)) return fail("bad_token", 400);
    if (!env.LIVE) return fail("no_storage", 503);
    const { input, error } = await body(request);
    if (error) return error;
    if (!sealed(b64urlDecode(input.data), MAX_MSG)) return fail("bad_data", 400);
    return link(env, t).fetch("https://do/msg", { method: "POST", body: JSON.stringify({ data: input.data, ip: await ipKey(request) }) });
  }
  if (path === "/live/v1/face" && request.method === "GET") {
    const t = url.searchParams.get("t") || "";
    if (!TOKEN.test(t)) return fail("bad_token", 400);
    if (!env.LIVE) return fail("no_storage", 503);
    const r = await link(env, t).fetch("https://do/face-get", { method: "POST" });
    if (r.status !== 200) return r;
    const f = await r.json();
    const etag = '"' + f.etag + '"';
    const headers = { "Cache-Control": "private, max-age=86400", "ETag": etag, "X-Content-Type-Options": "nosniff" };
    if ((request.headers.get("If-None-Match") || "") === etag) return new Response(null, { status: 304, headers });
    return new Response(b64urlDecode(f.data), { headers: { ...headers, "Content-Type": "application/octet-stream" } });
  }
  if (path === "/live/v1/face") {
    if (request.method !== "POST" && request.method !== "PUT") return fail("method", 405);
    if (!env.LIVE) return fail("no_storage", 503);
    const { input, error } = await body(request, MAX_FACE * 2);
    if (error) return error;
    const secret = b64urlDecode(input.secret);
    if (!secret || secret.length !== 32) return fail("bad_secret", 400);
    const token = await liveToken(secret);
    const t = url.searchParams.get("t");
    if (t && t !== token) return fail("bad_token", 400);
    const d = b64urlDecode(input.data);
    if (!sealed(d, MAX_FACE)) return fail("bad_data", 400);
    const etag = hex(await crypto.subtle.digest("SHA-256", d)).slice(0, 32);
    return link(env, token).fetch("https://do/face-put", { method: "POST", body: JSON.stringify({ data: input.data, etag }) });
  }
  const owner = { "/live/v1/put": 1, "/live/v1/beat": 1, "/live/v1/end": 1, "/live/v1/inbox": 1, "/live/v1/ack": 1, "/live/v1/reply": 1 };
  if (owner[path]) {
    if (request.method !== "POST") return fail("method", 405);
    if (!env.LIVE) return fail("no_storage", 503);
    const { input, error } = await body(request);
    if (error) return error;
    const secret = b64urlDecode(input.secret);
    if (!secret || secret.length !== 32) return fail("bad_secret", 400);
    const token = await liveToken(secret);
    const stub = link(env, token);
    if (path === "/live/v1/end") return stub.fetch("https://do/end", { method: "POST" });
    if (path === "/live/v1/beat") {
      if (!Number.isInteger(input.until)) return fail("bad_until", 400);
      return stub.fetch("https://do/beat", { method: "POST", body: JSON.stringify({ until: input.until }) });
    }
    if (path === "/live/v1/inbox") {
      const after = Number.isInteger(input.after) ? input.after : 0;
      return stub.fetch("https://do/inbox", { method: "POST", body: JSON.stringify({ after }) });
    }
    if (path === "/live/v1/ack") {
      if (!Number.isInteger(input.seq) || input.seq < 0) return fail("bad_seq", 400);
      return stub.fetch("https://do/ack", { method: "POST", body: JSON.stringify({ seq: input.seq }) });
    }
    if (path === "/live/v1/reply") {
      if (!sealed(b64urlDecode(input.data), MAX_MSG)) return fail("bad_data", 400);
      return stub.fetch("https://do/reply", { method: "POST", body: JSON.stringify({ data: input.data }) });
    }
    if (!sealed(b64urlDecode(input.data), MAX_DATA)) return fail("bad_data", 400);
    if (!Number.isInteger(input.until)) return fail("bad_until", 400);
    const put = JSON.stringify({ token, data: input.data, until: input.until });
    let r = await stub.fetch("https://do/put", { method: "POST", body: put });
    if (r.status === 428) {
      // a new link: counted per network address (hashed, kept an hour)
      const g = await env.LIVE.get(env.LIVE.idFromName("ip:" + await ipKey(request))).fetch("https://do/gate", { method: "POST" });
      if (g.status !== 200) return fail("slow_down", 429);
      r = await stub.fetch("https://do/put", { method: "POST", body: put, headers: { "X-Live-New": "1" } });
    }
    return r;
  }
  const m = path.match(/^\/live\/([A-Za-z0-9_-]{22})\/?$/);
  if (m && (request.method === "GET" || request.method === "HEAD")) return page();
  return fail("not_found", 404);
}

const link = (env, token) => env.LIVE.get(env.LIVE.idFromName("t:" + token));
const msgKey = (seq) => "m:" + String(seq).padStart(6, "0");

/// One live link (named "t:<token>") or one network address's counter of new links ("ip:<hash>").
export class LiveCore {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
    this.store = ctx.storage;
    this.minute = 0;
    this.gets = 0;
    this.ownerMinute = 0;
    this.ownerCalls = 0;
  }

  async fetch(request) {
    try {
      const p = new URL(request.url).pathname;
      if (p === "/put") return await this.put(await request.json(), request.headers.get("X-Live-New") === "1");
      if (p === "/beat") return await this.beat(await request.json());
      if (p === "/end") return await this.end();
      if (p === "/get") return await this.get();
      if (p === "/gate") return await this.gate();
      if (p === "/msg") return await this.msg(await request.json());
      if (p === "/inbox") return await this.inbox(await request.json());
      if (p === "/ack") return await this.ack(await request.json());
      if (p === "/reply") return await this.reply(await request.json());
      if (p === "/face-put") return await this.facePut(await request.json());
      if (p === "/face-get") return await this.faceGet();
      return fail("not_found", 404);
    } catch (e) {
      return fail("relay_error", 500);
    }
  }

  async slot() {
    const s = await this.store.get("s");
    if (s && now() >= s.exp) { await this.wipe(); return null; }
    return s || null;
  }

  async put({ token, data, until }, gated) {
    const t = now();
    let s = await this.slot();
    if (s && s.ended) return fail("ended", 410);
    if (!s) {
      if (!gated) return fail("gate", 428);
      s = { token, created: t, exp: t, at: 0, data: null, ended: null, hour: 0, puts: 0 };
    } else if (t - Math.max(s.at, s.hb || 0) < MIN_GAP) {
      return fail("slow_down", 429);
    }
    const hour = Math.floor(t / 3600);
    if (s.hour !== hour) { s.hour = hour; s.puts = 0; }
    if (s.puts >= PUTS_PER_HOUR) return fail("slow_down", 429);
    if (until < t + 30) return fail("bad_until", 400);
    s.puts += 1;
    s.exp = Math.min(until, s.created + MAX_AGE);
    s.at = t;
    s.data = data;
    await this.store.put("s", s);
    await this.store.setAlarm((s.exp + 5) * 1000);
    return json({ ok: true, token: s.token, exp: s.exp, mseq: s.mseq || 0 });
  }

  /// (2026-11-30) A heartbeat: the trip is as last put, the phone still there. Counted as a put; nothing stored but the time.
  async beat({ until }) {
    const t = now();
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    if (s.ended || !s.data) return fail("ended", 410);
    if (t - Math.max(s.at, s.hb || 0) < MIN_GAP) return fail("slow_down", 429);
    const hour = Math.floor(t / 3600);
    if (s.hour !== hour) { s.hour = hour; s.puts = 0; }
    if (s.puts >= PUTS_PER_HOUR) return fail("slow_down", 429);
    if (until < t + 30) return fail("bad_until", 400);
    s.puts += 1;
    s.exp = Math.min(until, s.created + MAX_AGE);
    s.hb = t;
    await this.store.put("s", s);
    await this.store.setAlarm((s.exp + 5) * 1000);
    return json({ ok: true, exp: s.exp, mseq: s.mseq || 0 });
  }

  async end() {
    const s = await this.slot();
    if (s && !s.ended) {
      // (kept, without the data or the messages, until it would have ended: so the page can say it ended)
      s.ended = now();
      s.data = null;
      s.exp = Math.max(s.created + MAX_AGE, now() + 60);
      await this.dropMessages();
      await this.store.put("s", s);
      await this.store.setAlarm((s.exp + 5) * 1000);
    }
    return json({ ok: true });
  }

  async dropMessages() {
    const keys = [];
    for (const prefix of ["m:", "r:"]) for (const k of (await this.store.list({ prefix })).keys()) keys.push(k);
    keys.push("rp", "f");
    for (let i = 0; i < keys.length; i += 100) await this.store.delete(keys.slice(i, i + 100));
  }

  async get() {
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    // (counted in memory: a view writes nothing)
    const minute = Math.floor(now() / 60);
    if (this.minute !== minute) { this.minute = minute; this.gets = 0; }
    this.gets += 1;
    if (this.gets > GETS_PER_MIN) return fail("slow_down", 429);
    if (s.ended || !s.data) return fail("ended", 410);
    const out = { data: s.data, at: s.at, exp: s.exp };
    if ((s.hb || 0) > s.at) out.hb = s.hb;
    if (s.mseq) { out.mseq = s.mseq; out.seen = s.seen || 0; }
    if (s.rseq) out.replies = (await this.store.get("rp")) || [];
    return json(out);
  }

  /// A message to the sharer (locked; from whoever has the link).
  async msg({ data, ip }) {
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    if (s.ended || !s.data) return fail("ended", 410);
    if ((s.mseq || 0) >= MAX_MSGS) return fail("full", 429);
    const t = now();
    const hour = Math.floor(t / 3600);
    const rk = "r:" + String(ip || "unknown").slice(0, 32);
    const r = (await this.store.get(rk)) || { last: 0, hour, n: 0 };
    if (r.hour !== hour) { r.hour = hour; r.n = 0; }
    if (t - r.last < MSG_GAP || r.n >= MSGS_PER_HOUR) return fail("slow_down", 429);
    r.last = t;
    r.n += 1;
    s.mseq = (s.mseq || 0) + 1;
    await this.store.put(msgKey(s.mseq), { seq: s.mseq, at: t, data });
    await this.store.put(rk, r);
    await this.store.put("s", s);
    return json({ ok: true, seq: s.mseq, at: t });
  }

  ownerSlow() {
    const minute = Math.floor(now() / 60);
    if (this.ownerMinute !== minute) { this.ownerMinute = minute; this.ownerCalls = 0; }
    this.ownerCalls += 1;
    return this.ownerCalls > OWNER_PER_MIN;
  }

  async inbox({ after }) {
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    if (s.ended) return fail("ended", 410);
    if (this.ownerSlow()) return fail("slow_down", 429);
    const msgs = [];
    const from = Math.max(0, after | 0);
    if ((s.mseq || 0) > from) {
      for (const [, v] of await this.store.list({ prefix: "m:", start: msgKey(from + 1) })) msgs.push(v);
    }
    return json({ msgs, mseq: s.mseq || 0, seen: s.seen || 0 });
  }

  async ack({ seq }) {
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    if (s.ended) return fail("ended", 410);
    if (this.ownerSlow()) return fail("slow_down", 429);
    const seen = Math.min(seq, s.mseq || 0);
    if (seen > (s.seen || 0)) { s.seen = seen; await this.store.put("s", s); }
    return json({ ok: true, seen: s.seen || 0 });
  }

  async reply({ data }) {
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    if (s.ended || !s.data) return fail("ended", 410);
    if (this.ownerSlow()) return fail("slow_down", 429);
    const t = now();
    if (t - (s.rat || 0) < REPLY_GAP) return fail("slow_down", 429);
    s.rseq = (s.rseq || 0) + 1;
    s.rat = t;
    const list = ((await this.store.get("rp")) || []).concat([{ seq: s.rseq, at: t, data }]).slice(-MAX_REPLIES);
    await this.store.put("rp", list);
    await this.store.put("s", s);
    return json({ ok: true, seq: s.rseq, at: t });
  }

  /// The sharer's picture (locked; only the phone with the secret puts it).
  async facePut({ data, etag }) {
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    if (s.ended || !s.data) return fail("ended", 410);
    const t = now(), hour = Math.floor(t / 3600);
    if (s.fhour !== hour) { s.fhour = hour; s.fn = 0; }
    if (t - (s.fat || 0) < FACE_GAP || s.fn >= FACES_PER_HOUR) return fail("slow_down", 429);
    s.fat = t; s.fn += 1;
    await this.store.put("f", { data, etag });
    await this.store.put("s", s);
    return json({ ok: true, etag });
  }

  async faceGet() {
    const s = await this.slot();
    if (!s) return fail("gone", 404);
    const minute = Math.floor(now() / 60);
    if (this.minute !== minute) { this.minute = minute; this.gets = 0; }
    this.gets += 1;
    if (this.gets > GETS_PER_MIN) return fail("slow_down", 429);
    if (s.ended || !s.data) return fail("ended", 410);
    const f = await this.store.get("f");
    return f ? json(f) : fail("none", 404);
  }

  async gate() {
    const hour = Math.floor(now() / 3600);
    const g = (await this.store.get("g")) || { hour, n: 0 };
    if (g.hour !== hour) { g.hour = hour; g.n = 0; }
    g.n += 1;
    await this.store.put("g", g);
    await this.store.setAlarm((hour + 1) * 3600 * 1000 + 60000);
    return g.n > NEW_PER_HOUR_PER_IP ? fail("slow_down", 429) : json({ ok: true });
  }

  async wipe() {
    await this.store.deleteAlarm();
    await this.store.deleteAll();
  }

  async alarm() {
    const s = await this.store.get("s");
    if (s && now() < s.exp) { await this.store.setAlarm((s.exp + 5) * 1000); return; }
    const g = await this.store.get("g");
    if (!s && g && g.hour === Math.floor(now() / 3600)) { await this.store.setAlarm((g.hour + 1) * 3600 * 1000 + 60000); return; }
    await this.wipe();
  }
}

// MARK: the page

// The map: MapLibre GL JS, pinned, with its hash (the browser refuses any other file); OpenFreeMap's dark style (no
// key, no cookies; the tiles see only the relay's name, never the link). Its worker runs from a blob: URL.
const ML = "https://unpkg.com/maplibre-gl@4.7.1/dist/";
const ML_JS_SRI = "sha384-SYKAG6cglRMN0RVvhNeBY0r3FYKNOJtznwA0v7B5Vp9tr31xAHsZC0DqkQ/pZDmj";
const ML_CSS_SRI = "sha384-MinO0mNliZ3vwppuPOUnGa+iq619pfMhLVUXfC4LHwSCvF9H+6P/KO4Q7qBOYV5V";
const TILES = "https://tiles.openfreemap.org";
// (2026-11-30) the app's icon (the iOS app icon, 96 px, rounded): the tab's icon and the "Open in Haltewekker" button's
export const ICON = "data:image/png;base64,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";
// (music, when the sharer's app sends what they listen to) album covers only from these
const COVERS = "https://i.scdn.co https://*.mzstatic.com https://lastfm.freetls.fastly.net";

export const CSP = "default-src 'none'; script-src 'self' https://unpkg.com; style-src 'unsafe-inline' https://unpkg.com; " +
  `img-src data: blob: ${TILES} ${COVERS}; connect-src 'self' ${TILES}; worker-src blob:; child-src blob:; ` +
  "base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

function page() {
  return new Response(PAGE, {
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "Content-Security-Policy": CSP,
      // (the map's tiles and its library see only the relay's name, never the link)
      "Referrer-Policy": "strict-origin",
      "X-Content-Type-Options": "nosniff",
      "X-Robots-Tag": "noindex, nofollow",
    },
  });
}

const PAGE = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><meta name="robots" content="noindex, nofollow">
<meta name="referrer" content="strict-origin"><meta name="theme-color" content="#111316"><meta name="color-scheme" content="dark">
<title>Live trip · Haltewekker</title>
<link rel="icon" type="image/png" href="${ICON}">
<link rel="stylesheet" href="${ML}maplibre-gl.css" integrity="${ML_CSS_SRI}" crossorigin="anonymous">
<style>
:root{--bg:#111316;--card:#1E2126;--card2:#2A2E34;--line:#3A3F47;--text:#F2F4F5;--sub:#A3ABB3;--acc:#3DD598;--yel:#E8A33D;--grey:#6B7280;--warn:#FF8A5C;--col:#E0632E}
*{box-sizing:border-box}
html,body{margin:0}
body{background:var(--bg);color:var(--text);font:16px/1.4 -apple-system,system-ui,"Segoe UI",Roboto,sans-serif;-webkit-text-size-adjust:100%}
button:focus-visible,a:focus-visible,input:focus-visible,textarea:focus-visible{outline:2px solid #F2F4F5;outline-offset:2px}
/* (2026-12-07, W1) the map on top, the trip under it on a page that scrolls; wide: the trip beside the map, 1 : 1.618 */
.mapblk{position:relative;height:max(260px,38.2vh);height:max(260px,38.2svh)}
#map{position:absolute;inset:0;background:var(--bg)}
.nomap #map{background:radial-gradient(120% 80% at 50% 20%,#1b1f24,#111316)}
.maplibregl-ctrl-attrib{background:rgba(17,19,22,.7)!important;color:var(--sub)}
.maplibregl-ctrl-attrib a{color:var(--sub)!important}
.maplibregl-ctrl-attrib-button{filter:invert(1)}
.maplibregl-ctrl-top-left{top:max(10px,env(safe-area-inset-top))!important;left:max(6px,env(safe-area-inset-left))!important}
.col{position:relative;z-index:3;margin-top:-24px;background:var(--card);border-radius:24px 24px 0 0;box-shadow:0 -8px 30px rgba(0,0,0,.35);
min-height:calc(100vh - max(260px,38.2vh) + 24px);display:flex;flex-direction:column}
.sbody{flex:1;padding:20px 18px 18px}
.sfoot{position:sticky;bottom:0;z-index:2;padding:8px 18px calc(10px + env(safe-area-inset-bottom));border-top:1px solid var(--line);background:var(--card)}
@media (min-width:900px){.page{display:grid;grid-template-columns:minmax(360px,1fr) minmax(0,1.618fr);height:100vh;height:100dvh;overflow:hidden}
.mapblk{grid-column:2;grid-row:1;height:auto}
.col{grid-column:1;grid-row:1;margin:0;border-radius:0;box-shadow:none;border-right:1px solid var(--line);min-height:0;height:100%;overflow-y:auto;scrollbar-width:thin}
.pill{display:none!important}.ghost{bottom:24px}}
.who{display:flex;gap:12px;align-items:center}.grow{flex:1;min-width:0}
.age{display:flex;align-items:center;gap:5px;font-size:12px;color:var(--sub);white-space:nowrap;align-self:flex-start;margin-top:22px}
.music{display:flex;gap:12px;align-items:center;background:var(--card2);border-radius:16px;padding:10px 12px;margin-top:14px}
.music p{margin:0}.cover{flex:none;width:44px;height:44px;border-radius:8px;overflow:hidden;display:inline-flex;align-items:center;justify-content:center;
color:#fff;font-size:20px;background:linear-gradient(135deg,#7B5CF0,#E0457B)}.cover img{width:100%;height:100%;object-fit:cover}
.lis{display:flex;align-items:center;gap:6px;font-size:11px;font-weight:800;letter-spacing:.6px;color:var(--acc);text-transform:uppercase}
.eq{display:inline-flex;align-items:flex-end;gap:2px;height:12px}
.eq i{width:2.5px;height:100%;background:var(--acc);border-radius:1px;transform-origin:bottom;transform:scaleY(.4);transition:transform .15s cubic-bezier(.25,.8,.35,1)}
.ago{font-size:11px;color:var(--sub);opacity:.7}.mt{font-weight:800;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.open{flex:none;font-size:13px;color:var(--text);text-decoration:none;border:1px solid var(--line);border-radius:10px;padding:0 10px;min-height:44px;display:inline-flex;align-items:center}
.face{flex:none;width:42px;height:42px;border-radius:50%;display:inline-flex;align-items:center;justify-content:center;font-weight:800;font-size:17px;color:#fff;background:#0E7A55;overflow:hidden}
.eyebrow{margin:0;font-size:13px;font-weight:800;letter-spacing:.8px;color:var(--acc);text-transform:uppercase}
.eyebrow.almost{color:var(--yel)}.eyebrow.grey{color:var(--sub)}.eyebrow.warn{color:var(--warn)}
h1{margin:0;font-size:20px;line-height:1.25;font-weight:800;overflow-wrap:anywhere}
.sub{margin:2px 0 0;font-size:14px;color:var(--sub);overflow-wrap:anywhere}
.big{display:flex;justify-content:space-between;align-items:flex-end;gap:12px;background:var(--card2);border-radius:16px;padding:12px 14px;margin-top:14px}
.big p{margin:0}.small{font-size:12px;color:var(--sub);margin:0}
.t1{font-size:32px;font-weight:800;line-height:1.1;font-variant-numeric:tabular-nums}
.t2{font-size:20px;font-weight:800;font-variant-numeric:tabular-nums}
.then{text-align:right}
.note{background:var(--card2);border-radius:16px;padding:12px 14px;margin-top:12px;font-size:15px;overflow-wrap:anywhere}
.note.warn{color:var(--warn);font-weight:700}
.legs{display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-top:14px;font-size:13px;color:var(--sub)}
.chip{display:inline-block;color:#fff;font-weight:800;font-size:12px;line-height:16px;border-radius:6px;padding:2px 7px;background:var(--col)}
.chip.done{opacity:.4}.chip.cur{outline:2px solid #fff;outline-offset:1px}
/* the stop list */
.stops{margin-top:22px;border-top:1px solid var(--line);padding-top:14px}
.sh{display:flex;align-items:baseline;justify-content:space-between;gap:8px;margin-bottom:4px}
.sh h2{margin:0;font-size:16px;font-weight:800}
.ol{list-style:none;margin:0;padding:0}
.li{display:grid;grid-template-rows:1fr;transition:grid-template-rows .34s cubic-bezier(.2,.8,.25,1),opacity .25s ease,visibility .34s}
.li.shut{grid-template-rows:0fr;opacity:0;visibility:hidden}
.lin{min-height:0;overflow:hidden}
.ri{position:relative;display:flex;gap:12px;align-items:flex-start;width:100%;min-height:52px;padding:12px 0 10px;margin:0;border:0;background:none;color:inherit;font:inherit;text-align:left}
button.ri{min-height:48px;cursor:pointer}
.ri.k-head{min-height:48px;padding-top:16px}.ri.k-now,.ri.k-change{min-height:56px}.ri.k-note,.ri.k-cancel{min-height:0;padding:0 0 8px}
.rail{position:absolute;left:67.5px;width:0;border-left:3px solid transparent}
.rail.t{top:0;height:22px}.rail.b{top:22px;bottom:0}.rail.dots{border-left:3px dotted var(--sub)}.rail.soon{opacity:.45}
.tm{width:50px;flex:none;font-size:13px;font-weight:700;line-height:20px;font-variant-numeric:tabular-nums}
.tm .chip{color:#14171A}
.lt{display:block;font-size:11px;font-weight:800;line-height:14px;color:var(--warn)}
.ptc{width:14px;flex:none}
.pt{position:absolute;left:69px;top:22px;transform:translate(-50%,-50%);z-index:1;display:flex;align-items:center;justify-content:center;
font-size:11px;font-weight:800;line-height:1;color:#14171A;white-space:nowrap;border-radius:50%}
.ri.k-head .pt{top:26px}
.pt-passed{width:8px;height:8px;background:var(--grey)}
.pt-ring{width:14px;height:14px;background:var(--card);border:3px solid var(--text)}
.open .pt-ring{opacity:0}
.pt-off{width:20px;height:20px;border:3px solid #fff;box-shadow:0 0 0 5px rgba(255,255,255,.12)}
.pt-change{width:22px;height:22px;background:var(--text);border-radius:6px;box-shadow:0 0 0 3px var(--card);font-size:15px}
.pt-walk{width:22px;height:22px;background:var(--card);border:2.5px dotted var(--sub)}
.pt-dest{width:16px;height:16px;background:var(--text);border:3px solid var(--card);box-shadow:0 0 0 2px var(--text)}
.pt-now{height:22px;padding:0 6px;border-radius:7px;border:2px solid #fff;box-shadow:0 0 0 4px rgba(255,255,255,.12);animation:pulse 2s ease-in-out infinite}
.bd{flex:1;min-width:0;display:flex;flex-direction:column}
.ri.k-now .bd{padding-left:10px}
.ti{font-size:15px;font-weight:700;line-height:20px;overflow-wrap:anywhere}
.su{font-size:12px;line-height:16px;color:var(--sub);margin-top:2px;overflow-wrap:anywhere}
.su:empty{display:none}.su.warn{color:var(--warn)}
.rt{flex:none;font-size:13px;font-weight:700;line-height:20px;display:flex;align-items:center;gap:6px;color:var(--sub);font-variant-numeric:tabular-nums}
.rt.go{color:var(--acc)}
.tag{display:inline-block;margin-right:6px;vertical-align:1px;font-size:11px;font-weight:800;line-height:16px;border-radius:5px;padding:0 6px;background:var(--text);color:#14171A}
.chev{display:inline-block;width:8px;height:8px;border-right:2.5px solid currentColor;border-bottom:2.5px solid currentColor;transform:translateY(-2px) rotate(45deg);transition:transform .3s cubic-bezier(.2,.8,.25,1)}
.open .chev{transform:translateY(2px) rotate(225deg)}
.ri.dim .tm,.ri.dim .ti{color:var(--sub)}.ri.dim .ti{font-size:14px}
.ri.strike .tm,.ri.strike .ti{text-decoration:line-through}
.ri.k-note .ti{font-size:13px;font-weight:600;color:var(--sub)}.ri.k-note.warn .ti{color:var(--warn)}
.ban{display:inline-block;background:var(--warn);color:#14171A;font-weight:800;font-size:13px;line-height:18px;border-radius:8px;padding:3px 10px}
.vh{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap}
.tl{list-style:none;margin:18px 0 0;padding:0;position:relative}
.tl::before{content:"";position:absolute;left:68px;top:10px;bottom:22px;width:2px;background:var(--line)}
.tl li{display:flex;gap:12px;align-items:flex-start;min-height:52px;position:relative}
.tl .tm{width:50px;flex:none;font-size:13px;font-weight:700;padding-top:1px;font-variant-numeric:tabular-nums}
.tl .pt{position:relative;left:auto;top:auto;transform:none;flex:none;width:14px;height:14px;border-radius:7px;margin-top:3px;background:var(--bg);border:3px solid var(--grey);z-index:1}
.tl .done .pt{background:var(--grey);border-color:var(--grey)}
.tl .now .pt{background:var(--col);border-color:var(--col);animation:pulse 2s ease-in-out infinite}
.tl .ti{font-weight:700;overflow-wrap:anywhere}.tl .su{font-size:12px;color:var(--sub);overflow-wrap:anywhere}
.tl .done .tm,.tl .done .ti{color:var(--sub)}
@keyframes pulse{0%,100%{box-shadow:0 0 0 4px rgba(255,255,255,.12)}50%{box-shadow:0 0 0 9px rgba(255,255,255,.04)}}
.dot{width:8px;height:8px;border-radius:4px;background:var(--acc);flex:none}
.dot.grey{background:var(--grey)}
.msg{margin-top:22px;border-top:1px solid var(--line);padding-top:14px}
.msg h2{margin:0 0 8px;font-size:16px;font-weight:800;overflow-wrap:anywhere}
.chips{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:8px}
.chips button,.send,.pill,.ghost{font:inherit;color:var(--text);background:var(--card2);border:0;border-radius:999px;padding:0 12px;min-height:44px;font-size:14px;cursor:pointer}
input,textarea{display:block;width:100%;font:inherit;font-size:16px;color:var(--text);background:var(--card2);border:1px solid transparent;border-radius:12px;padding:10px 12px;min-height:44px;margin:0 0 8px}
input:focus,textarea:focus{outline:none;border-color:var(--acc)}
textarea{resize:none;height:44px;margin:0;min-width:0}
.sfoot .compose{margin:0}
.compose{display:flex;gap:8px;align-items:center;background:var(--card2);border-radius:14px;padding:6px 6px 6px 4px;margin-bottom:8px}
.compose textarea{background:none;border:0;flex:1}
.row{display:flex;align-items:center;justify-content:space-between;gap:8px}
.send{background:var(--acc);color:#0B2A1E;font-weight:800;padding:0 18px}
.send:disabled{opacity:.5}
.sent{list-style:none;margin:10px 0 0;padding:0}
.sent li{background:var(--card2);border-radius:14px;padding:8px 12px;margin-top:6px;font-size:14px;overflow-wrap:anywhere}
.sent li.them{background:#16352A}
.sent .small{display:block;margin-top:2px}
.pill{position:absolute;top:max(12px,calc(env(safe-area-inset-top) + 8px));right:max(12px,env(safe-area-inset-right));z-index:4;display:inline-flex;align-items:center;gap:7px;
background:rgba(30,33,38,.92);text-decoration:none;font-weight:700;padding:0 14px 0 10px}
.pill img{border-radius:5px;flex:none}
.ghost{position:absolute;right:12px;bottom:36px;z-index:2;width:46px;height:46px;padding:0;border-radius:50%;
display:flex;align-items:center;justify-content:center;color:var(--acc);background:rgba(30,33,38,.94);box-shadow:0 2px 10px rgba(0,0,0,.35)}
.ghost svg{display:block;fill:none;stroke:currentColor}.ghost.on svg{fill:currentColor}
.mk{display:flex;align-items:center;justify-content:center;min-width:44px;height:30px;padding:0 8px;border-radius:9px;border:2.5px solid #fff;
color:#fff;font-weight:800;font-size:13px;background:var(--col);box-shadow:0 0 0 10px rgba(255,255,255,.08)}
.mk.old{filter:grayscale(1);opacity:.7}
.me{display:flex;align-items:center;justify-content:center;width:34px;height:34px;border-radius:50%;border:3px solid #fff;overflow:hidden;
color:#fff;font-weight:800;font-size:15px;background:#0E7A55;box-shadow:0 0 0 8px rgba(61,213,152,.18)}.me img,.face img{width:100%;height:100%;object-fit:cover}
.dest{width:16px;height:16px;border-radius:50%;background:#F2F4F5;border:3px solid #14171B;box-shadow:0 0 0 2px #F2F4F5}
.lbl{position:absolute;left:14px;top:50%;transform:translateY(-50%);font-size:12px;font-weight:800;line-height:1.25;color:var(--text);text-shadow:0 1px 3px #000,0 0 6px #000;white-space:nowrap}
.lbl small,.offl small{display:block;font-size:11px;font-weight:600;color:var(--sub)}
.offl{font-size:12px;font-weight:800;line-height:1.25;color:var(--text);white-space:nowrap;text-align:right;background:rgba(17,19,22,.88);border-radius:8px;padding:4px 8px;pointer-events:none}
.badge{width:16px;height:16px;border-radius:5px;background:#F2F4F5;color:#14171A;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;line-height:1;box-shadow:0 0 0 2px #14171B;pointer-events:none}
.foot{font-size:12px;color:var(--sub);margin:16px 0 0}
[hidden]{display:none!important}
@media (prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
</style></head><body>
<div id="page" class="page">
<div id="mapblk" class="mapblk">
<div id="map" aria-hidden="true"></div>
<a id="openApp" class="pill" hidden><img src="${ICON}" alt="" width="20" height="20">Open in Haltewekker</a>
<button id="recentre" class="ghost" type="button" aria-label="Show the trip and follow it" hidden><svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path transform="translate(-0.6 0.9)" d="M20.2 3.8 3.9 10.6c-.6.3-.6 1.2.1 1.4l6.4 1.8 1.8 6.4c.2.7 1.1.7 1.4.1z" stroke-linejoin="round" stroke-width="1.9"/></svg></button>
</div>
<main id="card" class="col">
<div id="sbody" class="sbody">
<div id="shead" class="who" aria-live="polite"><span id="face" class="face" aria-hidden="true">·</span><div class="grow">
<p id="eyebrow" class="eyebrow">Live trip</p><h1 id="head">Opening the trip…</h1><p id="sub" class="sub" hidden></p></div>
<span id="age" class="age" hidden><span id="ageDot" class="dot"></span><span id="ageText"></span></span></div>
<div id="music" class="music" hidden><span id="cover" class="cover" aria-hidden="true">♪</span><div class="grow">
<p class="lis"><span id="eq" class="eq" aria-hidden="true"></span><span id="lisText">Listening now</span></p>
<p id="muTitle" class="mt"></p><p id="muSub" class="small"></p><p id="muAge" class="ago" hidden></p></div>
<a id="muOpen" class="open" target="_blank" rel="noopener noreferrer" hidden>Open ↗</a></div>
<div id="big" class="big" hidden><div><p id="bigPlace" class="small"></p><p id="bigTime" class="t1"></p><p id="bigSub" class="small"></p></div>
<div id="then" class="then" hidden><p id="thenPlace" class="small"></p><p id="thenTime" class="t2"></p></div></div>
<div id="note" class="note" hidden></div>
<div id="legs" class="legs" hidden></div>
<section id="stops" class="stops" aria-labelledby="stopsHead" hidden>
<div class="sh"><h2 id="stopsHead">The whole trip</h2><p id="stopsSub" class="small"></p></div>
<ol id="sl" class="ol"></ol>
</section>
<ol id="tl" class="tl" hidden></ol>
<section id="msg" class="msg" hidden>
<h2 id="msgHead">Send a message</h2>
<p id="msgNote" class="small" hidden></p>
<div id="chips" class="chips"></div>
<input id="msgName" maxlength="40" autocomplete="nickname" placeholder="Your name (optional)" aria-label="Your name (optional)">
<p id="msgInfo" class="small" hidden></p>
<ul id="sent" class="sent"></ul>
</section>
<noscript><p class="sub">Turn on JavaScript to see the trip.</p></noscript>
<p class="foot">Only people with this link can see this trip. It ends when the trip does (at most 4 hours). The trip and the
messages are locked with a key that is only in the link (after the #), so the relay that passes them on can’t read them.
Made with Haltewekker.</p>
</div>
<div id="sfoot" class="sfoot" hidden>
<div class="compose"><textarea id="msgText" maxlength="280" rows="1" placeholder="Send a message…" aria-label="Your message"></textarea>
<button id="msgSend" class="send" type="button">Send</button></div>
</div>
</main>
</div>
<script src="${ML}maplibre-gl.js" integrity="${ML_JS_SRI}" crossorigin="anonymous" defer></script>
<script src="/live/app.js" defer></script></body></html>`;
