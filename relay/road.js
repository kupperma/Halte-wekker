// Haltewekker relay (2026-11-30): the road a ride really takes (the track, or a bus's streets), for the live page.
//
//  GET /live/v1/road?mode=train|bus|tram|metro|ferry&from=<lat,lon>&to=<lat,lon>[&at=<unix s>][&line=<line>]
//    -> 200 {"shape": "<Google's encoded polyline, 5 decimals, at most 200 points>"}
//       404 {"error":"none"} (no such ride found: the page keeps its straight line) · 400 bad_request · 429 slow_down
//       502 transitous
//  The live page asks for a ride whose payload has no road of its own (only where it goes from and to, or its stops):
//  a 0.30 app's, or a ride the phone hasn't saved yet. The trip stays locked on the relay: the page sends only the
//  ride's two stops, its mode and line and when it leaves. The relay plans that ride on Transitous (no transfers), takes
//  the ride's leg nearest that time between those stops, and passes its legGeometry on, simplified. Kept a week per
//  ride (mode, line, the two stops) in this Worker and in Cloudflare's cache; a miss 10 minutes. At most 30 asks a
//  minute per network address (hashed, in memory). Nothing is logged.

const PLAN = "https://api.transitous.org/api/v5/plan";
const UA = { headers: { "User-Agent": "Haltewekker/1.0 (https://github.com/kupperma/Halte-wekker)" } };
const MODES = {
  train: { ask: "RAIL", ok: /RAIL|LONG_DISTANCE|HIGHSPEED/ },
  bus: { ask: "BUS,COACH", ok: /BUS|COACH/ },
  tram: { ask: "TRAM", ok: /TRAM/ },
  metro: { ask: "SUBWAY,METRO", ok: /SUBWAY|METRO/ },
  ferry: { ask: "FERRY", ok: /FERRY/ },
};
const PT = /^(-?\d{1,2}(?:\.\d{1,7})?),(-?\d{1,3}(?:\.\d{1,7})?)$/;
const KEEP_FOR = 7 * 86400_000;
const MISS_FOR = 600_000;
const PER_MINUTE = 30;
const KEEP = 500;
const MAX_POINTS = 200;
/** How far the ride's own stops may be from the ones asked (m), and its time from the one asked (s). */
const NEAR = 1500;
const SOON = 45 * 60;

const roads = new Map();  // ride -> {at, shape}
const asks = new Map();   // ip hash -> {minute, n}

/** Only for the tests. */
export function resetRoads() { roads.clear(); asks.clear(); }

function trim(map) { while (map.size > KEEP) map.delete(map.keys().next().value); }

/** Google's encoded polyline at `precision` decimals -> [[lat, lon]…]. */
export function decodePolyline(p, precision = 5) {
  const out = [];
  if (typeof p !== "string") return out;
  const f = Math.pow(10, precision);
  let i = 0, lat = 0, lon = 0;
  while (i < p.length && out.length < 20000) {
    for (let k = 0; k < 2; k++) {
      let shift = 0, res = 0, b;
      do { b = p.charCodeAt(i++) - 63; res |= (b & 31) << shift; shift += 5; } while (b >= 32 && i < p.length);
      const d = res & 1 ? ~(res >> 1) : res >> 1;
      if (k === 0) lat += d; else lon += d;
    }
    out.push([lat / f, lon / f]);
  }
  return out;
}

/** [[lat, lon]…] in whole 1e-5 degrees -> Google's encoded polyline (5 decimals). */
function encode(pts) {
  let out = "", plat = 0, plon = 0;
  const one = (v) => {
    let x = v < 0 ? ~(v << 1) : v << 1;
    while (x >= 0x20) { out += String.fromCharCode((0x20 | (x & 0x1f)) + 63); x >>= 5; }
    out += String.fromCharCode(x + 63);
  };
  for (const [a, b] of pts) { one(a - plat); one(b - plon); plat = a; plon = b; }
  return out;
}

/** Douglas–Peucker on whole 1e-5 degrees (tolerance in those units). */
function simplify(pts, tol) {
  if (pts.length < 3) return pts.slice();
  const keep = new Array(pts.length).fill(false);
  keep[0] = keep[pts.length - 1] = true;
  const stack = [[0, pts.length - 1]];
  const t2 = tol * tol;
  while (stack.length) {
    const [a, b] = stack.pop();
    const [ax, ay] = pts[a], [bx, by] = pts[b];
    const dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy;
    let md = -1, mi = -1;
    for (let i = a + 1; i < b; i++) {
      const [px, py] = pts[i];
      let d;
      if (l2 === 0) d = (px - ax) ** 2 + (py - ay) ** 2;
      else {
        const f = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / l2));
        d = (ax + f * dx - px) ** 2 + (ay + f * dy - py) ** 2;
      }
      if (d > md) { md = d; mi = i; }
    }
    if (md > t2) { keep[mi] = true; stack.push([a, mi], [mi, b]); }
  }
  return pts.filter((_, i) => keep[i]);
}

/** A road as the page takes it: 5 decimals, no repeats, at most `max` points; null: under two. */
export function slimRoad(latlon, max = MAX_POINTS) {
  const q = (x) => Math.round(x * 1e5);
  const d = [];
  for (const [a, b] of latlon) {
    const p = [q(a), q(b)];
    if (!d.length || d[d.length - 1][0] !== p[0] || d[d.length - 1][1] !== p[1]) d.push(p);
  }
  if (d.length < 2) return null;
  let tol = 1, r = simplify(d, tol);
  while (r.length > max) { tol *= 2; r = simplify(d, tol); }
  return encode(r);
}

function metres(a, b) {
  const k = Math.PI / 180;
  const x = (b[1] - a[1]) * k * Math.cos(((a[0] + b[0]) / 2) * k), y = (b[0] - a[0]) * k;
  return Math.sqrt(x * x + y * y) * 6371000;
}

const fold = (s) => (typeof s === "string" ? s : "").toLowerCase().replace(/[^a-z0-9]+/g, "");

/** Transitous' plan answer -> the ride's road ([[lat, lon]…]), or null: the leg of this mode between these two stops
 *  that leaves nearest `at` (within 45 min; that line's first, when one has it). */
export function pickRoad(answer, mode, from, to, at, line) {
  const m = MODES[mode];
  const its = answer && Array.isArray(answer.itineraries) ? answer.itineraries : [];
  let best = null, bestScore = Infinity;
  for (const it of its) {
    const legs = it && Array.isArray(it.legs) ? it.legs : [];
    for (const l of legs) {
      if (!l || typeof l.mode !== "string" || !m.ok.test(l.mode)) continue;
      const g = l.legGeometry;
      if (!g || typeof g.points !== "string" || !l.from || !l.to) continue;
      const a = [Number(l.from.lat), Number(l.from.lon)], b = [Number(l.to.lat), Number(l.to.lon)];
      if (![...a, ...b].every(Number.isFinite) || metres(a, from) > NEAR || metres(b, to) > NEAR) continue;
      const t = Date.parse(l.scheduledStartTime || l.startTime) / 1000;
      const off = Number.isFinite(t) && at ? Math.abs(t - at) : 0;
      if (off > SOON) continue;
      const same = line && (fold(l.routeShortName) === fold(line) || fold(l.displayName) === fold(line));
      const score = off + (line && !same ? 3600 : 0);
      if (score < bestScore) {
        const prec = Number.isInteger(g.precision) && g.precision >= 5 && g.precision <= 7 ? g.precision : 5;
        const pts = decodePolyline(g.points, prec);
        if (pts.length >= 2) { best = pts; bestScore = score; }
      }
    }
  }
  return best;
}

async function ipKey(request) {
  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("hw-road-v1:" + ip));
  return [...new Uint8Array(d).slice(0, 12)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function point(s) {
  const x = PT.exec(s || "");
  if (!x) return null;
  const p = [Number(x[1]), Number(x[2])];
  return Math.abs(p[0]) <= 90 && Math.abs(p[1]) <= 180 ? p : null;
}

const iso = (s) => new Date(s * 1000).toISOString().replace(/\.\d{3}Z$/, "Z");

/** /live/v1/road. `fetchImpl`, `nowFn` and `cache` (Cloudflare's, or null) for the tests. */
export async function road(request, url, cors, fetchImpl = fetch, nowFn = Date.now, cache = undefined) {
  const answer = (status, body, maxAge = 0) => new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json", "Cache-Control": maxAge > 0 ? `max-age=${maxAge}` : "no-store" },
  });
  if (request.method !== "GET") return answer(405, { error: "method" });
  const P = url.searchParams;
  for (const k of P.keys()) if (!["mode", "from", "to", "at", "line"].includes(k)) return answer(400, { error: "bad_request" });
  const mode = P.get("mode") || "";
  const from = point(P.get("from")), to = point(P.get("to"));
  const line = (P.get("line") || "").slice(0, 20);
  const atRaw = P.get("at");
  if (!MODES[mode] || !from || !to || (atRaw !== null && !/^\d{9,11}$/.test(atRaw))) return answer(400, { error: "bad_request" });
  const far = metres(from, to);
  if (far < 150 || far > 1_500_000) return answer(404, { error: "none" });

  const now = nowFn();
  const ip = await ipKey(request);
  const minute = Math.floor(now / 60_000);
  const a = asks.get(ip);
  if (a && a.minute === minute) {
    if (a.n >= PER_MINUTE) return answer(429, { error: "slow_down" });
    a.n += 1;
  } else {
    asks.delete(ip);
    asks.set(ip, { minute, n: 1 });
    trim(asks);
  }

  // (a ride's road doesn't change with the time: one per mode, line and its two stops, to about 10 m)
  const r4 = (p) => p[0].toFixed(4) + "," + p[1].toFixed(4);
  const id = mode + "|" + fold(line) + "|" + r4(from) + "|" + r4(to);
  const hit = roads.get(id);
  if (hit && now - hit.at < (hit.shape ? KEEP_FOR : MISS_FOR)) {
    return hit.shape ? answer(200, { shape: hit.shape }, 86400) : answer(404, { error: "none" }, 600);
  }
  const store = cache !== undefined ? cache : (typeof caches !== "undefined" && caches.default ? caches.default : null);
  const ck = "https://road.haltewekker.invalid/v1/" + encodeURIComponent(id);
  if (store) {
    try {
      const c = await store.match(ck);
      if (c) {
        const j = await c.json();
        if (j && typeof j.shape === "string") {
          roads.delete(id); roads.set(id, { at: now, shape: j.shape }); trim(roads);
          return answer(200, { shape: j.shape }, 86400);
        }
      }
    } catch (e) { /* not kept */ }
  }

  let at = atRaw !== null ? Number(atRaw) : Math.floor(now / 1000);
  if (Math.abs(at - now / 1000) > 2 * 86400) at = Math.floor(now / 1000);
  const q = `?fromPlace=${from[0]},${from[1]}&toPlace=${to[0]},${to[1]}&time=${iso(at - 120)}&maxTransfers=0` +
    `&transitModes=${MODES[mode].ask}&numItineraries=5&maxPreTransitTime=900&maxPostTransitTime=900`;
  let shape = null;
  try {
    const r = await fetchImpl(PLAN + q, UA);
    if (r.status !== 200) return answer(502, { error: "transitous" });
    const pts = pickRoad(await r.json(), mode, from, to, atRaw !== null ? at : 0, line);
    shape = pts ? slimRoad(pts) : null;
  } catch (e) {
    return answer(502, { error: "transitous" });
  }
  roads.delete(id);
  roads.set(id, { at: now, shape });
  trim(roads);
  if (shape && store) {
    try {
      await store.put(ck, new Response(JSON.stringify({ shape }), { headers: { "Content-Type": "application/json", "Cache-Control": "max-age=604800" } }));
    } catch (e) { /* not kept */ }
  }
  return shape ? answer(200, { shape }, 86400) : answer(404, { error: "none" }, 600);
}
