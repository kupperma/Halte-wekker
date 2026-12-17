// Haltewekker relay (power wave P4, DECISIONS D4 / D21): OVapi's bus times for a few lines only.
//
//  GET /ov/v1/tripupdates?lines=<route>,<route>,…   (1 to 8 OVapi route ids: what follows "nl-OpenOV_" in a
//                                                     Transitous routeId, e.g. lines=167811,167860)
//    -> 200 application/x-protobuf: a GTFS-Realtime FeedMessage in OVapi's own format: OVapi's header exactly as it came
//       (its timestamp too), then only the entities whose trip is on one of those lines, each byte for byte as in the
//       whole feed, in the whole feed's order. So the apps read it with exactly the code that reads the whole feed.
//       Entities with a trip update but no route id the relay can read go into every answer (a line can never lose one).
//    -> 400 bad_request (no lines, more than 8, a strange one, or another parameter); 429 busy (the day's asks are spent,
//       Retry-After: until 00:00 UTC); 501 not_configured (no Durable Object binding); 502 OVapi didn't answer (and no
//       copy younger than a minute is kept) or its answer is not a feed.
//
// Why: the whole feed is about 2 MB (gzipped) for the whole country, asked every minute or three while someone waits
// for a bus with no live time of its own, and every minute on such a bus. One line is a few KB.
// What the relay learns: which lines someone watches (never the trip, the stop or where you are); nothing is stored.
// The apps fall back to OVapi's whole feed when this answer is missing, fails, is not a feed or is too old
// (docs/trip-lines-vectors.json).
//
// One copy of the whole feed is kept in memory for everyone, in one Durable Object (`OvLinesCore`: reading the feed
// takes more CPU than a plain request may use on the free plan), at most 60 s after OVapi last said it is current: it is
// checked again (a conditional GET, gzipped: OVapi answers 304 when nothing changed) once it is 15 s old, so an answer is
// about 15 s behind the whole feed at most while OVapi answers within 1.5 s (WAIT_MS); a slower check answers from the
// copy (never more than 60 s behind; the apps' age rule still applies) and goes on for the next ask. Reading it once per new feed only walks the protobuf's lengths and each
// trip's route id (no full decode); each answer then only copies the entities of its lines. The other routes never
// touch this Durable Object, and its asks are capped per day (DAY_MAX) so Friends, logs and live links keep their share.

export const SOURCE = "https://gtfs.ovapi.nl/nl/tripUpdates.pb";
export const PATH = "/ov/v1/tripupdates";
export const USER_AGENT = "Haltewekker-relay/1.0 (+https://github.com/kupperma/Halte-wekker)";
export const MAX_LINES = 8;
export const RECHECK_MS = 15000;
export const KEEP_MS = 60000;
/** (review fix) How long an ask waits for a check of a copy that is still current (at most KEEP_MS old) before it is
 *  answered from that copy; the check goes on for the next ask. Without a current copy, an ask waits for the check. */
export const WAIT_MS = 1500;

const LINE = /^[A-Za-z0-9._:-]{1,40}$/;

/** The asked lines, sorted and once each; null: not a good ask (none, more than 8, a strange one, another parameter). */
export function parseLines(url) {
  const keys = [...url.searchParams.keys()];
  if (keys.length !== 1 || keys[0] !== "lines") return null;
  const raw = url.searchParams.get("lines") || "";
  const parts = raw.split(",");
  if (parts.some((p) => !LINE.test(p))) return null;
  const set = [...new Set(parts)].sort();
  if (set.length === 0 || set.length > MAX_LINES) return null;
  return set;
}

// A protobuf walker over a Uint8Array: varints up to 2^53 (lengths and keys), -1 on anything cut short.
function varint(b, i, end, out) {
  let r = 0, mul = 1;
  for (let k = 0; k < 8 && i < end; k++) {
    const c = b[i++];
    r += (c & 0x7f) * mul;
    if (c < 0x80) { out.v = r; return i; }
    mul *= 128;
  }
  return -1;
}

/** Skips one field's value of wire type `w` at `i`; the index after it, or -1 (cut short, a group, an unknown type). */
function skip(b, i, end, w, out) {
  if (w === 0) { while (i < end && b[i] >= 0x80) i++; return i < end ? i + 1 : -1; }
  if (w === 1) return i + 8 <= end ? i + 8 : -1;
  if (w === 5) return i + 4 <= end ? i + 4 : -1;
  if (w === 2) { const j = varint(b, i, end, out); return j < 0 || j + out.v > end ? -1 : j + out.v; }
  return -1;
}

function ascii(b, s, e) {
  let t = "";
  for (let i = s; i < e; i++) t += String.fromCharCode(b[i]);
  return t;
}

/** The route id of one entity [s, e): its trip_update (3) → trip (1) → route_id (5). undefined: no trip update (not
 *  ours); null: a trip update whose route id can't be read. */
function routeOf(b, s, e, o) {
  let i = s, tu = -1, tuEnd = -1;
  while (i < e) {
    i = varint(b, i, e, o); if (i < 0) return null;
    const key = o.v, f = Math.floor(key / 8), w = key % 8;
    if (f === 3 && w === 2) {
      const j = varint(b, i, e, o); if (j < 0 || j + o.v > e) return null;
      tu = j; tuEnd = j + o.v; i = tuEnd;
    } else { i = skip(b, i, e, w, o); if (i < 0) return tu < 0 ? undefined : null; }
  }
  if (tu < 0) return undefined;
  i = tu;
  while (i < tuEnd) {
    i = varint(b, i, tuEnd, o); if (i < 0) return null;
    const key = o.v, f = Math.floor(key / 8), w = key % 8;
    if (f === 1 && w === 2) {
      const j = varint(b, i, tuEnd, o); if (j < 0 || j + o.v > tuEnd) return null;
      const de = j + o.v;
      let route = null;
      let k = j;
      while (k < de) {
        k = varint(b, k, de, o); if (k < 0) return null;
        const kk = o.v, g = Math.floor(kk / 8), wt = kk % 8;
        if (g === 5 && wt === 2) {
          const m = varint(b, k, de, o); if (m < 0 || m + o.v > de) return null;
          route = ascii(b, m, m + o.v); k = m + o.v;
        } else { k = skip(b, k, de, wt, o); if (k < 0) return null; }
      }
      return route && LINE.test(route) ? route : null;
    }
    i = skip(b, i, tuEnd, w, o); if (i < 0) return null;
  }
  return null;
}

/**
 * Reads the whole feed once: where its header is (the whole field, tag and length too), its timestamp, and for each route
 * id the entities on it (each the whole field: [start, end) pairs). null: not a feed (cut short, no header, no timestamp).
 */
export function indexFeed(b) {
  const o = { v: 0 };
  const end = b.length;
  let i = 0, header = null, timestamp = null;
  const routes = new Map();
  const loose = [];
  let entities = 0;
  while (i < end) {
    const start = i;
    i = varint(b, i, end, o); if (i < 0) return null;
    const key = o.v, f = Math.floor(key / 8), w = key % 8;
    if (f === 0) return null;
    if (w !== 2) { i = skip(b, i, end, w, o); if (i < 0) return null; continue; }
    const j = varint(b, i, end, o); if (j < 0 || j + o.v > end) return null;
    const s = j, e = j + o.v;
    i = e;
    if (f === 1) {
      header = [start, e];
      let k = s;
      while (k < e) {
        k = varint(b, k, e, o); if (k < 0) return null;
        const hk = o.v, g = Math.floor(hk / 8), wt = hk % 8;
        if (g === 3 && wt === 0) {
          k = varint(b, k, e, o); if (k < 0) return null;
          if (o.v > 0 && o.v < 2 ** 40) timestamp = o.v;
        } else { k = skip(b, k, e, wt, o); if (k < 0) return null; }
      }
    } else if (f === 2) {
      entities++;
      const r = routeOf(b, s, e, o);
      if (r === undefined) continue;
      if (r === null) { loose.push(start, e); continue; }
      let list = routes.get(r);
      if (!list) { list = []; routes.set(r, list); }
      list.push(start, e);
    }
  }
  if (!header || timestamp === null) return null;
  return { header, timestamp, routes, loose, entities };
}

/** The answer for `lines`: the header, then the entities of those lines (and the loose ones) in the feed's order. */
export function filterFeed(b, index, lines) {
  const picked = [];
  for (const l of lines) {
    const list = index.routes.get(l);
    if (list) for (let k = 0; k < list.length; k += 2) picked.push([list[k], list[k + 1]]);
  }
  for (let k = 0; k < index.loose.length; k += 2) picked.push([index.loose[k], index.loose[k + 1]]);
  picked.sort((x, y) => x[0] - y[0]);
  const [hs, he] = index.header;
  let size = he - hs;
  for (const [s, e] of picked) size += e - s;
  const out = new Uint8Array(size);
  out.set(b.subarray(hs, he), 0);
  let at = he - hs;
  for (const [s, e] of picked) { out.set(b.subarray(s, e), at); at += e - s; }
  return out;
}

/** Seconds to the next 00:00 UTC (the day's ask budget resets then). */
export function toMidnight(nowMs) {
  const d = new Date(nowMs);
  const next = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate() + 1);
  return Math.max(1, Math.ceil((next - nowMs) / 1000));
}

/**
 * The work, in one Durable Object ("OvLines", one instance for everyone: wrangler.jsonc): reading the whole feed takes
 * a few ms of CPU, more than a plain request may use on the free plan, and a Durable Object request may use 30 s. It is
 * the only place that holds the copy, so there is one copy for everyone. `fetchImpl` and `nowFn` (ms) for the tests.
 * At most [DAY_MAX] asks a day (UTC) reach it (counted in memory, so a fresh start counts from 0): Friends, the shared
 * logs and the live links use the same Durable Object allowance, and they come first. After that: 429 until midnight.
 */
export const DAY_MAX = 20000;

export class OvLinesCore {
  constructor(ctx, env, fetchImpl = (u, i) => fetch(u, i), nowFn = Date.now, sleep = (ms) => new Promise((res) => setTimeout(res, ms))) {
    this.ctx = ctx;
    this.env = env;
    this.fetchImpl = fetchImpl;
    this.nowFn = nowFn;
    this.sleep = sleep;
    this.kept = null;     // { bytes, index, etag, modified, checked (ms: when OVapi last said it is current) }
    this.inflight = null;
    this.day = -1;
    this.asks = 0;
  }

  async refresh() {
    const kept = this.kept;
    // (review fix) gzipped from OVapi (about 2 MB instead of about 6): the Workers runtime asks for it and unpacks it
    // itself, as for the relay's other upstream asks
    const headers = { "User-Agent": USER_AGENT };
    if (kept && kept.etag) headers["If-None-Match"] = kept.etag;
    if (kept && kept.modified) headers["If-Modified-Since"] = kept.modified;
    let r;
    try { r = await this.fetchImpl(SOURCE, { headers }); } catch (e) { return; }
    if (r.status === 304 && kept) { kept.checked = this.nowFn(); return; }
    if (r.status !== 200) return;
    let bytes;
    try { bytes = new Uint8Array(await r.arrayBuffer()); } catch (e) { return; }
    const index = indexFeed(bytes);
    if (!index) return;
    this.kept = { bytes, index, etag: r.headers.get("ETag"), modified: r.headers.get("Last-Modified"), checked: this.nowFn() };
  }

  async fetch(request) {
    const url = new URL(request.url);
    const lines = parseLines(url);
    if (!lines) return new Response("bad_request", { status: 400 });
    const now = this.nowFn();
    const day = Math.floor(now / 86400000);
    if (day !== this.day) { this.day = day; this.asks = 0; }
    if (this.asks >= DAY_MAX) return new Response("busy", { status: 429, headers: { "Retry-After": String(toMidnight(now)) } });
    this.asks++;
    if (!this.kept || now - this.kept.checked >= RECHECK_MS) {
      if (!this.inflight) {
        this.inflight = this.refresh().finally(() => { this.inflight = null; });
        try { if (this.ctx && typeof this.ctx.waitUntil === "function") this.ctx.waitUntil(this.inflight); } catch (e) { /* none */ }
      }
      // (review fix) a copy OVapi confirmed at most KEEP_MS ago answers once WAIT_MS has passed, so a slow OVapi never
      // holds the app's ask (its own limit is 4 s, then the whole feed): the check goes on, the next ask has its result
      if (this.kept && now - this.kept.checked <= KEEP_MS) await Promise.race([this.inflight, this.sleep(WAIT_MS)]);
      else await this.inflight;
    }
    if (!this.kept || this.nowFn() - this.kept.checked > KEEP_MS) return new Response("OVapi didn't answer", { status: 502 });
    return new Response(filterFeed(this.kept.bytes, this.kept.index, lines), {
      status: 200,
      headers: { "Content-Type": "application/x-protobuf", "Cache-Control": "no-store" },
    });
  }
}

const CLOSED = "https://ov.haltewekker.invalid/v1/closed";

/**
 * The route in the plain Worker: checks the ask (cheap), then asks the Durable Object. While the day's budget is spent
 * (a 429 from it), this place (Cloudflare's cache, per data centre) answers 429 itself until midnight UTC, without
 * asking the Durable Object. `cache` (Cloudflare's, or null) for the tests.
 */
export async function ovLines(request, env, url, cors, cache = undefined) {
  const answer = (status, text, extra = {}) => new Response(text, { status, headers: { ...cors, ...extra } });
  if (request.method !== "GET") return answer(405, "method");
  const lines = parseLines(url);
  if (!lines) return answer(400, "bad_request");
  if (!env.OVLINES) return answer(501, "not_configured");
  const store = cache !== undefined ? cache : (typeof caches !== "undefined" && caches.default ? caches.default : null);
  if (store) {
    try {
      const c = await store.match(CLOSED);
      if (c) return answer(429, "busy", { "Retry-After": c.headers.get("Retry-After") || "3600" });
    } catch (e) { /* not kept */ }
  }
  let r;
  try {
    const stub = env.OVLINES.get(env.OVLINES.idFromName("feed"));
    r = await stub.fetch("https://do" + PATH + "?lines=" + lines.join(","));
  } catch (e) {
    return answer(502, "relay error");
  }
  if (r.status === 429) {
    const wait = r.headers.get("Retry-After") || "3600";
    if (store) {
      try {
        await store.put(CLOSED, new Response("busy", { headers: { "Cache-Control": "max-age=" + wait, "Retry-After": wait } }));
      } catch (e) { /* not kept */ }
    }
    return answer(429, "busy", { "Retry-After": wait });
  }
  const headers = { ...cors };
  for (const k of ["Content-Type", "Cache-Control"]) { const v = r.headers.get(k); if (v) headers[k] = v; }
  // gzipped on the way to the phone (the Workers runtime compresses a body sent with this header): about a third
  if (r.status === 200 && /\bgzip\b/.test(request.headers.get("Accept-Encoding") || "")) headers["Content-Encoding"] = "gzip";
  return new Response(r.body, { status: r.status, headers });
}
