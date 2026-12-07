// The live-trip page's script (served as /live/app.js by live.js). Kept as plain JavaScript in a String.raw, so it
// reads as code: no backticks and no dollar-brace in it. It runs in the viewer's browser only.
//
// What it does: reads the link's token (path) and key (fragment, never sent anywhere), polls /live/v1/get every 10 s
// while the page is visible, decrypts the trip with WebCrypto and draws it: a dark map (MapLibre GL JS + OpenFreeMap,
// when they load) with the ride's road, its stops, the destination and the vehicle gliding between updates, and a card
// with who, where, the big arrival time, the legs and the whole trip as a timeline. Payload v1 (0.30 apps: one ride and
// the trip's end) and v2 (the whole trip, see the friends spec "As built (relay 2026-11-27)") both draw. Messages to the
// sharer are locked with the same key (AAD "hw-live-msg-v1\n" + token); their answers (AAD "hw-live-reply-v1\n" + token)
// come with each poll. (2026-11-30) A ride the payload draws as a straight line gets its real road from
// /live/v1/road (road.js); a song from Last.fm (music "fm") is asked from /music/v1/now every 10 s, the newer one wins.
// (2026-12-06) Was 15 s and 30 s: a new song took up to a minute to show here. A song the phone last saw 45 s or more ago
// says so, faintly ("updated 50 s ago").
// (2026-12-07, W1) The map on top and the trip under it (beside it, 1 : 1.618, on a wide screen): the whole trip as its
// stops (stopList; docs/live-stops-vectors.json), the haltes on the map (haltes), and what NS says about a train in the
// app's words (notices; TrainNotice). Payload v2's additions for them (legs[i].stops, legs[i].notes, a stop's p) come
// from newer apps; an older app's trip draws as before, with the ride you're on as its stops.
// `window.HWLive` holds the pure parts, for relay/test-live.mjs.
export const APP_JS = String.raw`(function () {
  "use strict";
  var W = window, D = document;
  var token = (location.pathname.split("/")[2] || "").replace(/\/$/, "");
  var key = null, timer = null, ticker = null, over = false, errors = 0, last = null, lastAt = 0, lastBeat = null, model = null;
  var seen = 0, replies = {}, sending = false;
  var TILES = "https://tiles.openfreemap.org";
  var reduce = false;
  try { reduce = !!(W.matchMedia && W.matchMedia("(prefers-reduced-motion: reduce)").matches); } catch (e) {}

  // MARK: the key (only ever in the fragment). "#<key>" or "#k=<key>", %-encoded or not, with whatever an app glued
  // on after it; standard base64 ("+", "/") reads too.
  function keyFrom(h) {
    var s = String(h || "").replace(/^#/, "");
    try { s = decodeURIComponent(s); } catch (e) {}
    s = s.replace(/\s+/g, "");
    var m = s.match(/(?:^|[&;?])k=([^&;]*)/);
    if (m) s = m[1];
    s = s.replace(/\+/g, "-").replace(/\//g, "_");
    var b = s.match(/^[A-Za-z0-9_-]{43}/);
    return b ? b[0] : s.replace(/=+$/, "");
  }
  // A key that worked once is kept in this browser (for this link only); it goes when the link has ended.
  var saved = null;
  try { saved = W.localStorage || null; } catch (e) { saved = null; }
  function getItem(k) { try { return saved ? saved.getItem(k) || "" : ""; } catch (e) { return ""; } }
  function setItem(k, v) { try { if (saved) saved.setItem(k, v); } catch (e) {} }
  function dropItem(k) { try { if (saved) saved.removeItem(k); } catch (e) {} }
  function forget() { dropItem("hw-live:" + token); dropItem("hw-live-sent:" + token); }
  var keyText = keyFrom(location.hash), keyKept = false;
  if (!keyText) { keyText = getItem("hw-live:" + token); keyKept = !!keyText; }

  function b64u(s) {
    if (!/^[A-Za-z0-9_-]+={0,2}$/.test(s)) return null;
    s = s.replace(/=+$/, "").replace(/-/g, "+").replace(/_/g, "/");
    while (s.length % 4) s += "=";
    var b = atob(s), u = new Uint8Array(b.length);
    for (var i = 0; i < b.length; i++) u[i] = b.charCodeAt(i);
    return u;
  }
  function toB64u(u) {
    var s = "";
    for (var i = 0; i < u.length; i++) s += String.fromCharCode(u[i]);
    return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  }

  // MARK: words (English; times in the viewer's clock)
  function two(n) { return (n < 10 ? "0" : "") + n; }
  function hhmm(t) { var d = new Date(t * 1000); return two(d.getHours()) + ":" + two(d.getMinutes()); }
  function num(x) { return typeof x === "number" && isFinite(x) ? x : null; }
  function str(x, max) { return typeof x === "string" ? x.replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, max || 60) : ""; }
  function join(a) { return a.filter(function (x) { return !!x; }).join(" · "); }
  function cap(s) { return s ? s.charAt(0).toUpperCase() + s.slice(1) : s; }
  function plural(n, one) { return n + " " + one + (n === 1 ? "" : "s"); }
  function inMin(t, now) {
    if (num(t) === null) return "";
    var m = Math.round((t - now) / 60);
    return m <= 0 ? "now" : "in " + m + " min";
  }
  function ago(sec) {
    sec = Math.max(0, Math.round(sec));
    return sec < 60 ? sec + " s" : sec < 3600 ? Math.round(sec / 60) + " min" : Math.round(sec / 3600) + " h";
  }
  function lateWords(n) { return num(n) === null ? "" : n >= 1 ? n + " min late" : "on time"; }
  function isRide(l) { return l && l.mode !== "walk" && l.mode !== "more"; }
  function isTrain(l) { return l.mode === "train"; }
  /// "bus 305", "the IC 3512", "the IC", "the train", "the bus", "tram 1"
  function vehicle(l) {
    var line = str(l.line, 20), n = str(l.num, 12), mode = str(l.mode, 12) || "bus";
    if (mode === "train") return line ? "the " + (n ? line + " " + n : line) : "the train";
    return line ? mode + " " + line : "the " + mode;
  }
  /// "Bus 305", "IC 3512", "Train"
  function vtitle(l) {
    var line = str(l.line, 20), n = str(l.num, 12), mode = str(l.mode, 12) || "bus";
    if (mode === "train") return line ? (n ? line + " " + n : line) : "Train";
    return line ? cap(mode) + " " + line : cap(mode);
  }
  function chipText(l) { return str(l.line, 8) || (isTrain(l) ? "Train" : cap(str(l.mode, 8) || "bus")); }
  function colour(l) {
    if (l && /^[0-9A-Fa-f]{6}$/.test(l.color || "")) return "#" + l.color;
    var m = l ? l.mode : "bus", line = str(l && l.line, 20).toUpperCase();
    if (m === "train") return /^(SPR|SPRINTER|S\d|SNG)/.test(line) ? "#0A93B5" : "#3B44B0";
    if (m === "tram" || m === "metro") return "#7A55B0";
    if (m === "ferry") return "#2A7898";
    return "#E0632E";
  }
  function plat(l) {
    var p = str(l.depPlatform, 8);
    return p ? (isTrain(l) ? "platform " + p : "stop " + p) : "";
  }
  function seat(l) {
    var c = num(l.coach), d = str(l.deck, 10);
    return c !== null ? "coach " + c + (d ? ", " + d + " deck" : "") : "";
  }
  var FACES = ["#0E7A55", "#3B44B0", "#0A93B5", "#E0632E", "#7A55B0", "#2A7898"];
  function face(s, n) {
    var c = /^[0-9A-Fa-f]{6}$/.test(s.face || "") ? "#" + s.face : null;
    if (!c) {
      var h = 0;
      for (var i = 0; i < n.length; i++) h = (h * 31 + n.charCodeAt(i)) & 0xffff;
      c = FACES[h % FACES.length];
    }
    var ch = Array.from ? Array.from(n)[0] || "?" : n.charAt(0) || "?";
    return { letter: ch.toUpperCase(), color: c };
  }
  function stage(s) { return ["waiting", "riding", "change", "arrived"].indexOf(s.state) >= 0 ? s.state : "riding"; }

  // MARK: the road (Google's encoded polyline, 5 decimals)
  function decode(p) {
    var out = [], i = 0, lat = 0, lon = 0;
    if (typeof p !== "string") return out;
    while (i < p.length && out.length < 1000) {
      for (var k = 0; k < 2; k++) {
        var shift = 0, res = 0, b;
        do { b = p.charCodeAt(i++) - 63; res |= (b & 31) << shift; shift += 5; } while (b >= 32 && i < p.length);
        var d = res & 1 ? ~(res >> 1) : res >> 1;
        if (k === 0) lat += d; else lon += d;
      }
      out.push([lon / 1e5, lat / 1e5]);
    }
    return out;
  }
  /// Splits a road at the point nearest p: [done, rest] (each [[lon, lat]…]).
  function split(pts, p) {
    if (!p || pts.length < 2) return [[], pts];
    var k = Math.cos(p[1] * Math.PI / 180), best = 0, bestD = Infinity, bestF = 0;
    for (var i = 0; i + 1 < pts.length; i++) {
      var ax = pts[i][0] * k, ay = pts[i][1], bx = pts[i + 1][0] * k, by = pts[i + 1][1], px = p[0] * k, py = p[1];
      var dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy;
      var f = l2 > 0 ? Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / l2)) : 0;
      var ex = ax + f * dx - px, ey = ay + f * dy - py, d = ex * ex + ey * ey;
      if (d < bestD) { bestD = d; best = i; bestF = f; }
    }
    var a = pts[best], b2 = pts[best + 1];
    var q = [a[0] + bestF * (b2[0] - a[0]), a[1] + bestF * (b2[1] - a[1])];
    return [pts.slice(0, best + 1).concat([q]), [q].concat(pts.slice(best + 1))];
  }

  // MARK: music ("listening now"): only from these services, covers only from their image hosts
  function music(m, now) {
    if (!m || typeof m !== "object") return null;
    var title = str(m.title, 80);
    if (!title) return null;
    var at = typeof m.at === "string" ? Date.parse(m.at) / 1000 : num(m.at);
    if (!at || isNaN(at) || now - at > 600) return null;
    function host(u, ok) {
      if (typeof u !== "string" || u.length > 500) return "";
      try { var x = new URL(u); return x.protocol === "https:" && ok(x.hostname) ? x.href : ""; } catch (e) { return ""; }
    }
    return {
      title: title, sub: join([str(m.artist, 60), str(m.app, 20)]),
      url: host(m.url, function (h) { return h === "open.spotify.com" || h === "music.apple.com" || h === "www.last.fm"; }),
      cover: host(m.coverUrl, function (h) { return h === "i.scdn.co" || /\.mzstatic\.com$/.test(h) || h === "lastfm.freetls.fastly.net"; }),
      // (2026-11-30) over 3 minutes since anyone saw it playing: "Last played", the bars still
      old: now - at > 180,
      // (2026-12-06) seen 45 s or more ago (and not "Last played" yet): how long ago, faintly
      ago: agoText(now - at),
    };
  }
  function agoText(s) {
    if (!(s >= 45) || s > 180) return "";
    return s < 90 ? "updated " + Math.round(s) + " s ago" : "updated " + Math.round(s / 60) + " min ago";
  }

  /// (2026-11-30) The sharer's Last.fm name when the song comes from there (payload v2 music "fm", with "fmApp"
  /// "spotify" | "lastfm"): the page then asks the relay itself what's playing, so the song is new while the phone is
  /// quiet. null: not from Last.fm (Apple Music's comes only from the phone).
  function feed(s) {
    var m = s && s.music;
    if (!m || typeof m !== "object" || typeof m.fm !== "string" || !/^[A-Za-z][A-Za-z0-9_-]{1,14}$/.test(m.fm)) return null;
    return { user: m.fm, app: m.fmApp === "lastfm" ? "lastfm" : "spotify" };
  }
  /// The newest of the two: the payload's song or the relay's answer for the same user (polled: {user, app, body}).
  /// The relay's says nothing is playing and it's newer: no song.
  function freshest(m, polled) {
    if (!polled || !polled.body || !m || typeof m !== "object" || polled.user !== m.fm) return m;
    var b = polled.body, pa = typeof m.at === "string" ? Date.parse(m.at) : NaN, ra = typeof b.at === "string" ? Date.parse(b.at) : NaN;
    if (isNaN(ra) || (!isNaN(pa) && pa > ra)) return m;
    if (b.nowPlaying !== true || typeof b.title !== "string") return null;
    return { title: b.title, artist: b.artist, app: b.app, url: b.url, coverUrl: b.coverUrl, at: b.at, fm: m.fm, fmApp: m.fmApp };
  }

  // MARK: (2026-11-30) the road a ride really takes, from the relay (/live/v1/road), for a ride the payload has only
  // as a straight line (where it goes from and to) or as its stops: a 0.30 app's, or a ride the phone hasn't saved.
  var RIDES = { train: 1, bus: 1, tram: 1, metro: 1, ferry: 1 };
  function pt5(p) { return p[1].toFixed(5) + "," + p[0].toFixed(5); }
  /// The rides to ask for: [{leg (index, -1: the state's own road), q (the query)}], at most 4, in trip order.
  function roadAsks(s) {
    var out = [], legs = s && Array.isArray(s.legs) ? s.legs : [];
    if (!legs.length) return out;
    var cur = Math.max(0, Math.min(legs.length - 1, Math.floor(num(s.leg) || 0)));
    while (cur < legs.length - 1 && !isRide(legs[cur])) cur++;
    var own = decode(s.shape).length > 1;
    var stops = Array.isArray(s.stops) ? s.stops.filter(function (x) { return x && num(x.lat) !== null && num(x.lon) !== null; }) : [];
    for (var i = cur; i < legs.length && out.length < 4; i++) {
      var g = legs[i];
      if (!g || typeof g !== "object" || !RIDES[g.mode]) continue;
      var geo = decode(g.shape), a = null, b = null;
      if (i === cur && own) continue;
      if (geo.length > 2) continue;
      if (geo.length === 2) { a = geo[0]; b = geo[1]; }
      else if (i === cur && stops.length > 1) { a = [stops[0].lon, stops[0].lat]; b = [stops[stops.length - 1].lon, stops[stops.length - 1].lat]; }
      if (!a) continue;
      var line = str(g.line, 20);
      out.push({ leg: i, q: "mode=" + g.mode + (line ? "&line=" + encodeURIComponent(line) : "") + "&from=" + pt5(a) + "&to=" + pt5(b) +
        (num(g.dep) !== null && g.dep > 1e9 ? "&at=" + Math.floor(g.dep) : "") });
    }
    return out;
  }
  /// The state with the roads found (roads: query -> encoded road): on its leg, and as the state's own for the current.
  function withRoads(s, roads) {
    var asks = roadAsks(s), found = asks.filter(function (x) { return typeof roads[x.q] === "string"; });
    if (!found.length) return s;
    var o = {}, k;
    for (k in s) if (Object.prototype.hasOwnProperty.call(s, k)) o[k] = s[k];
    o.legs = s.legs.slice();
    var cur = asks.length ? Math.max(0, Math.min(s.legs.length - 1, Math.floor(num(s.leg) || 0))) : 0;
    while (cur < s.legs.length - 1 && !isRide(s.legs[cur])) cur++;
    found.forEach(function (x) {
      var g = {};
      for (k in s.legs[x.leg]) if (Object.prototype.hasOwnProperty.call(s.legs[x.leg], k)) g[k] = s.legs[x.leg][k];
      g.shape = roads[x.q];
      o.legs[x.leg] = g;
      if (x.leg === cur) o.shape = roads[x.q];
    });
    return o;
  }

  // MARK: (2026-12-07) what NS says about a train, in the app's own words (TrainNotice.line, English; the same vectors,
  // docs/train-notice-vectors.json), from payload v2's legs[i].notes: [{k: "cancelled" | "endsEarly" | "shorter" |
  // "busy", st (where it ends), r (why, as NS said it), cut: "yes" | "may" | "no" (it ends before your stop)}]
  var REASONS = [["defecte trein", "broken-down train"], ["defect materieel", "broken-down train"], ["seinstoring", "signal failure"],
    ["wisselstoring", "points failure"], ["stroomstoring", "power failure"], ["storing", "a fault"],
    ["aanrijding met een persoon", "a person hit by a train"], ["aanrijding", "a collision"], ["werkzaamheden", "engineering works"],
    ["spoorwerkzaamheden", "engineering works"], ["defect spoor", "track damage"], ["weersomstandigheden", "the weather"],
    ["personeelstekort", "staff shortage"], ["koperdiefstal", "cable theft"], ["inzet van hulpdiensten", "emergency services at work"],
    ["een eerdere verstoring", "an earlier disruption"], ["eerdere verstoring", "an earlier disruption"], ["brand", "a fire"],
    ["persoon op het spoor", "a person on the track"]];
  function reasonWords(r) {
    var l = String(r).toLowerCase().split("broken down").join("broken-down");
    for (var i = 0; i < REASONS.length; i++) if (l === REASONS[i][0] || l === REASONS[i][1].toLowerCase()) return REASONS[i][1];
    return r;
  }
  /// One notice as the app says it ({kind, station, reason, text}; exit: where you get off, "" for none; cut).
  function noticeLine(n, exit, cut) {
    if (n.kind === "cancelled") return "Cancelled";
    if (n.kind === "shorter") return "Shorter train, extra busy and may be full";
    if (n.kind === "busy") return "Extra busy";
    if (n.kind !== "endsEarly") return n.text || "";
    var head = "Ends at " + (n.station || "") + (n.reason ? " (" + reasonWords(n.reason) + ")" : "");
    if (!exit) return head;
    return cut === "yes" ? head + " — you need another train to " + exit : cut === "may" ? head + " — it may not get you to " + exit : head;
  }
  function noticeWarns(kind, cut) { return kind === "info" ? false : kind === "endsEarly" ? cut !== "no" : true; }
  var NOTE_ORDER = { cancelled: 1, endsEarly: 2, shorter: 3, busy: 4 };
  /// A leg's notices as shown: [{kind, text, warn}], cancelled first, one of each kind.
  function notices(l) {
    var a = l && Array.isArray(l.notes) ? l.notes : [], out = [], seen = {};
    for (var i = 0; i < a.length && i < 8; i++) {
      var n = a[i];
      if (!n || typeof n !== "object" || !NOTE_ORDER[n.k] || seen[n.k]) continue;
      var x = { kind: n.k, station: str(n.st, 40), reason: str(n.r, 60) }, cut = n.cut === "yes" || n.cut === "no" ? n.cut : "may";
      if (x.kind === "endsEarly" && !x.station) continue;
      seen[n.k] = 1;
      out.push({ kind: x.kind, text: noticeLine(x, str(l.to, 40), cut), warn: noticeWarns(x.kind, cut) });
    }
    return out.sort(function (p, q) { return NOTE_ORDER[p.kind] - NOTE_ORDER[q.kind]; });
  }

  // MARK: (2026-12-07) the whole trip as a list of stops (pure): each ride's head (its line, how late, what NS says),
  // the ride you're on split where you are ("N stops passed", folded; "now"; the stops to come; where you get off),
  // a later ride's stops folded behind "Show N stops" (payload v2's legs[i].stops, from apps after 0.54.9 / 0.21.11;
  // without them, one row from where to where), the changes between rides with their minutes and platforms, and the end.
  // Rails: "#RRGGBB" a ride done, "#RRGGBB~" a ride to come, "dots" a walk or a change, "" none.
  function legStops(g) {
    return g && Array.isArray(g.stops) ? g.stops.filter(function (x) { return x && typeof x === "object" && str(x.name, 40); }).slice(0, 40) : [];
  }
  function walkMins(w) { return num(w.mins) || (num(w.arr) !== null && num(w.dep) !== null ? Math.max(1, Math.round((w.arr - w.dep) / 60)) : 0); }
  function lateTag(n) { return num(n) !== null && n >= 1 ? "+" + Math.round(n) : ""; }
  function stopLate(x) { return lateTag(num(x.t) !== null && num(x.p) !== null ? (x.t - x.p) / 60 : null); }
  function arrPlat(l) { var p = str(l.arrPlatform, 8); return p ? (isTrain(l) ? "platform " + p : "stop " + p) : ""; }
  function lrow(o) {
    return { k: o.k, key: o.key || "", fold: o.fold || "", time: o.time || "", late: o.late || "", title: o.title || "", sub: o.sub || "",
      tag: o.tag || "", right: o.right || "", green: !!o.green, warn: !!o.warn, dim: !!o.dim, strike: !!o.strike, pt: o.pt || "none",
      col: o.col || "", chip: o.chip || "", rt: o.rt || "", rb: o.rb || "", alt: o.alt || null, n: o.n || 0 };
  }
  function stopList(legs, cur, st, s, stops, next, dest, end, now, stale, posWords) {
    var rides = [], rows = [], arrived = st === "arrived", riding = st === "riding";
    for (var i = 0; i < legs.length; i++) if (isRide(legs[i])) rides.push(i);
    if (!rides.length) return null;
    function tm(x) { return num(x) !== null ? hhmm(x) : ""; }
    function soon(t) {
      if (num(t) === null || arrived) return { right: "", green: false };
      var m = Math.round((t - now) / 60);
      // (green only for what's live and 10 minutes or less away)
      return { right: m <= 0 ? "now" : "in " + m + " min", green: !stale && m <= 10 };
    }
    function R(c, done) { return c + (done ? "" : "~"); }
    function name(x) { return str(x.name, 40); }
    for (var j = 0; j < rides.length; j++) {
      var li = rides[j], l = legs[li], col = colour(l), done = arrived || li < cur, here = !arrived && li === cur;
      var ns = notices(l), cancelled = ns.some(function (n) { return n.kind === "cancelled"; });
      var lt = here && num(s.late) !== null ? s.late : num(l.late);
      var title = vtitle(l) + (str(l.to) ? " to " + str(l.to) : "");
      var on = here && riding;
      var below = done || on ? R(col, true) : "dots";
      rows.push(lrow({ k: "head", key: "h" + li, chip: chipText(l), col: col, title: title, dim: done, strike: cancelled,
        sub: join([done || on ? "" : plat(l), cancelled || done ? "" : lateWords(lt)]), warn: !done && !cancelled && lt >= 1, rt: "dots", rb: below }));
      if (!done) ns.forEach(function (n) {
        rows.push(lrow({ k: n.kind === "cancelled" ? "cancel" : "note", key: "n" + li + n.kind, title: n.text, warn: n.warn, rt: below, rb: below }));
      });
      var ls = here ? stops : legStops(l), lastK = ls.length - 1;
      if (here) {
        var nx = riding ? Math.max(0, Math.min(lastK, next)) : 0;
        if (riding && nx > 0) {
          var fk = "p" + li, passed = ls.slice(0, nx), names = passed.map(name);
          rows.push(lrow({ k: "fold", key: fk, n: passed.length, title: plural(passed.length, "stop") + " passed", dim: true,
            sub: names.slice(0, 3).join(", ") + (names.length > 3 ? "…" : ""), right: "Show", pt: "passed", rt: R(col, true), rb: R(col, true),
            alt: { title: "Hide passed stops", sub: "", right: "Hide" } }));
          passed.forEach(function (x, k) {
            rows.push(lrow({ k: "stop", key: "s" + li + "-" + k, fold: fk, time: tm(x.t), late: stopLate(x),
              title: name(x), sub: k === 0 ? "got on" : "", pt: "passed", dim: true, rt: R(col, true), rb: R(col, true) }));
          });
        }
        if (riding) {
          var a = nx > 0 && ls.length ? name(ls[nx - 1]) : "", b = ls.length ? name(ls[nx]) : "";
          rows.push(lrow({ k: "now", key: "now", time: "now", pt: "now", chip: chipText(l), col: col, title: cap("on " + vehicle(l)),
            sub: join([a && b ? "between " + a + " and " + b : b ? "next " + b : "", posWords ? posWords + " ago" : ""]), rt: R(col, true), rb: R(col, false) }));
        } else {
          var p = plat(l);
          rows.push(lrow({ k: "now", key: "now", time: "now", pt: "now", chip: chipText(l), col: col, rt: "dots", rb: R(col, false),
            title: p ? "Waiting " + (isTrain(l) ? "on " : "at ") + p : (j === 0 ? "Waiting at " : "Changing at ") + (str(l.from) || "the stop"),
            sub: vtitle(l) + " leaves " + (num(l.dep) !== null ? inMin(l.dep, now) : "soon") }));
        }
        var from = riding && ls.length > 1 ? nx : 0;
        if (ls.length < 2) { ls = [{ name: str(l.to), t: riding && num(s.eta) !== null ? s.eta : l.arr }]; from = 0; }
        for (var k = from; k < ls.length; k++) {
          var x = ls[k], sn = soon(x.t);
          if (k === ls.length - 1) {
            var eta = riding && num(s.eta) !== null ? s.eta : num(x.t) !== null ? x.t : l.arr, se = soon(eta);
            rows.push(lrow({ k: "stop", key: "s" + li + "-" + k, time: tm(eta), late: stopLate(x), title: name(x) || str(l.to), tag: "Get off", sub: arrPlat(l),
              right: se.right, green: se.green, pt: "off", col: col, strike: cancelled, rt: R(col, false), rb: "dots" }));
          } else {
            rows.push(lrow({ k: "stop", key: "s" + li + "-" + k, time: tm(x.t), late: stopLate(x), title: name(x), tag: !riding && k === 0 ? "Get on" : "",
              sub: !riding && k === 0 ? plat(l) : "", right: sn.right, green: sn.green, pt: "ring", strike: cancelled, rt: R(col, false), rb: R(col, false) }));
          }
        }
      } else {
        var dur = num(l.dep) !== null && num(l.arr) !== null && l.arr > l.dep ? Math.round((l.arr - l.dep) / 60) + " min" : "";
        var span = (str(l.from) || "Start") + " → " + (str(l.to) || "the end");
        if (!done && ls.length >= 2) {
          var lf = "l" + li;
          rows.push(lrow({ k: "fold", key: lf, n: ls.length, time: tm(l.dep), late: lateTag(lt), title: span, sub: dur, right: "Show " + plural(ls.length, "stop"),
            pt: "ring", strike: cancelled, rt: "dots", rb: R(col, false), alt: { title: span, sub: dur, right: "Hide" } }));
          ls.forEach(function (x, k2) {
            var lst = k2 === ls.length - 1;
            rows.push(lrow({ k: "stop", key: "s" + li + "-" + k2, fold: lf, time: tm(x.t), late: stopLate(x),
              title: name(x), sub: k2 === 0 ? plat(l) : lst ? join(["get off", arrPlat(l)]) : "", pt: "ring", strike: cancelled, rt: R(col, false), rb: lst ? "dots" : R(col, false) }));
          });
        } else {
          rows.push(lrow({ k: "stop", key: "r" + li, time: tm(l.dep), late: done ? "" : lateTag(lt), title: span, sub: done ? "" : join([plat(l), dur]),
            pt: done ? "passed" : "ring", dim: done, strike: cancelled, rt: done ? R(col, true) : "dots", rb: done ? R(col, true) : "dots" }));
        }
      }
      // the change to the next ride: its minutes (live), from which platform or stop to which, the walk
      if (j + 1 < rides.length) {
        var ni = rides[j + 1], n2 = legs[ni], w = null;
        for (var q = li + 1; q < ni; q++) if (legs[q].mode === "walk") w = legs[q];
        var arrT = on && num(s.eta) !== null ? s.eta : num(l.arr);
        var gap = arrT !== null && num(n2.dep) !== null ? Math.round((n2.dep - arrT) / 60) : null, wm = w ? walkMins(w) : 0;
        var fromP = arrPlat(l), toP = plat(n2), cdone = arrived || cur > ni || (cur === ni && riding);
        var tight = !cdone && gap !== null && gap < Math.max(2, wm);
        rows.push(lrow({ k: "change", key: "c" + li, time: gap !== null ? Math.max(0, gap) + " min" : "", title: cdone ? "Changed" : "Change", dim: cdone,
          sub: join([fromP && toP ? fromP + " → " + toP : toP ? "to " + toP : "", wm ? "walk " + wm + " min" : "", tight ? "tight" : ""]), warn: tight,
          pt: "change", rt: "dots", rb: "dots" }));
      }
    }
    var lastL = legs[legs.length - 1], lastRide = legs[rides[rides.length - 1]];
    var wEnd = lastL.mode === "walk" ? walkMins(lastL) : 0;
    if (wEnd) rows.push(lrow({ k: "walk", key: "w", time: arrived ? "" : tm(lastRide.arr), title: "Walk " + wEnd + " min", pt: "walk", dim: arrived, rt: "dots", rb: "dots" }));
    if (dest && (wEnd || dest !== str(lastRide.to))) {
      rows.push(lrow({ k: "dest", key: "d", time: arrived ? tm(s.eta) : tm(end), title: dest, sub: arrived ? "arrived" : join(["arrives", wEnd ? wEnd + " min walk" : ""]),
        pt: "dest", rt: "dots" }));
    } else if (arrived) {
      rows[rows.length - 1].sub = "arrived";
    }
    rows[0].rt = "";
    rows[rows.length - 1].rb = "";
    var first = num(legs[rides[0]].dep);
    var sub = (arrived ? "Arrived" : stale ? "Times as last seen" : "Live times") + (first !== null && num(end) !== null ? " · " + tm(first) + " → " + tm(end) : "");
    return { sub: sub, rows: rows };
  }

  /// (2026-12-07) The haltes on the map (pure): every stop of the rides the page knows, from the ride you're on on
  /// (passed: small and dim; to come: white rings; where you get off: bigger, in the ride's colour). A later ride's
  /// first stop is a change (the route's ring and badge). Named only for big stations (an intercity's stops, not a
  /// sprinter's or a bus's); MapLibre leaves out a name that would overlap another.
  function bigLine(l) { return isTrain(l) && !/^(SPR|SPRINTER|S\d|SNG)/.test(str(l.line, 20).toUpperCase()); }
  function haltes(legs, cur, st, stops, next) {
    var out = [], arrived = st === "arrived";
    function ok(x) { return x && num(x.lat) !== null && num(x.lon) !== null && Math.abs(x.lat) <= 90 && Math.abs(x.lon) <= 180 && (Math.abs(x.lat) > 0.01 || Math.abs(x.lon) > 0.01); }
    for (var i = 0; i < legs.length && out.length < 160; i++) {
      var l = legs[i];
      if (!isRide(l)) continue;
      var here = i === cur && !arrived, ls = (i === cur ? stops : legStops(l)).filter(ok), big = bigLine(l), done = arrived || i < cur;
      var nx = here && st === "riding" ? Math.max(0, Math.min(ls.length - 1, next)) : 0;
      for (var k = 0; k < ls.length; k++) {
        if (i > cur && k === 0 && !arrived) continue;
        var x = ls[k], kind = done || (here && k < nx) ? "passed" : here && k === ls.length - 1 ? "off" : "ring";
        out.push({ lon: x.lon, lat: x.lat, k: kind, big: big, col: colour(l), name: kind === "ring" && big ? str(x.name, 40) : "" });
      }
    }
    return out;
  }

  // MARK: the view: everything the page shows, from a state (pure)
  function view(s, relayAt, now, beatAt) {
    var n = str(s.name, 40) || "Your friend", st = stage(s);
    var legs = Array.isArray(s.legs) ? s.legs.filter(function (l) { return l && typeof l === "object"; }).slice(0, 12) : [];
    var v2 = legs.length > 0, cur = 0;
    if (!v2) {
      legs = [{ mode: str(s.mode, 12) || "bus", line: s.line, num: s.num, from: s.from, to: s.to, dep: s.dep, arr: s.eta, late: s.late }];
      if (s.dest && s.dest !== s.to) legs.push({ mode: "more", to: s.dest, arr: s.end });
    } else {
      cur = Math.max(0, Math.min(legs.length - 1, Math.floor(num(s.leg) || 0)));
      while (cur < legs.length - 1 && !isRide(legs[cur])) cur++;
    }
    var l = legs[cur], lastLeg = legs[legs.length - 1];
    var dest = str(lastLeg.to) || str(s.dest) || str(s.to);
    var end = num(s.end) !== null ? s.end : num(lastLeg.arr);
    var eta = num(s.eta) !== null ? s.eta : num(l.arr);
    var dep = num(s.dep) !== null ? s.dep : num(l.dep);
    var late = num(s.late) !== null ? s.late : num(l.late);
    var stops = v2 && Array.isArray(s.stops) ? s.stops.filter(function (x) { return x && num(x.lat) !== null && num(x.lon) !== null; }).slice(0, 80) : [];
    var next = Math.max(0, Math.min(stops.length - 1, Math.floor(num(s.next) || 0)));
    var stopsLeft = stops.length ? stops.length - next : 0;
    var t = Math.min(num(s.t) || relayAt || now, relayAt || num(s.t) || now);
    // (2026-11-30) a heartbeat since: the phone is there and the trip is as it was
    if (num(beatAt) !== null && beatAt > t) t = Math.min(beatAt, now);
    var age = now - t;
    var stale = st !== "arrived" && age > 180;
    var almost = st === "riding" && eta !== null && (eta - now <= 180 || (stops.length > 1 && next >= stops.length - 1 && eta - now <= 300));
    var nextRide = null;
    for (var i = cur + 1; i < legs.length; i++) if (isRide(legs[i])) { nextRide = legs[i]; break; }
    var col = colour(l);
    var m = { face: face(s, n), col: col, eyebrow: { text: "Live", cls: "" }, head: "", sub: "", big: null, note: "", legs: [],
      timeline: [], age: null, msgs: s.inbox === true, name: n, music: music(s.music, now), title: "" };
    if (st === "arrived") m.eyebrow = { text: "Arrived", cls: "" };
    else if (stale) m.eyebrow = { text: "Last seen " + hhmm(t), cls: "grey" };
    else if (almost) m.eyebrow = { text: "Almost there", cls: "almost" };
    else if (st === "waiting") m.eyebrow = { text: "Waiting", cls: "" };
    else if (st === "change") m.eyebrow = { text: "Changing", cls: "" };
    var pos = s.pos && num(s.pos.lat) !== null && num(s.pos.lon) !== null ? s.pos : null;
    var posWords = "";
    if (pos && num(pos.at) !== null) posWords = (pos.src === "gps" ? "GPS " : "phone ") + ago(now - pos.at);
    // who and where
    if (st === "arrived") {
      m.head = n + " arrived";
      m.sub = join([str(s.to) || dest, num(s.eta) !== null ? hhmm(s.eta) : ""]);
      m.note = "The live trip has ended. The link stops working soon.";
    } else if (st === "waiting") {
      m.head = n + " is waiting for " + vehicle(l);
      m.sub = join([str(l.from) ? "at " + str(l.from) : "", dep !== null ? "leaves " + hhmm(dep) : "", lateWords(late)]);
    } else if (st === "change") {
      var at = str(l.from) || str(s.from);
      m.head = n + " is changing" + (at ? " at " + at : "");
      m.sub = l.line ? "then " + vehicle(l) + (str(l.to) ? " to " + str(l.to) : "") + (dep !== null ? " at " + hhmm(dep) : "") : "";
      var walk = cur > 0 && legs[cur - 1].mode === "walk" ? legs[cur - 1] : null;
      var leaves = vtitle(l) + " leaves " + (dep !== null ? inMin(dep, now) : "soon");
      if (walk && num(walk.arr) !== null && now < walk.arr) m.note = join(["Walking " + (num(walk.mins) || Math.max(1, Math.round((walk.arr - walk.dep) / 60))) + " min" + (plat(l) ? " to " + plat(l) : ""), leaves]);
      else m.note = plat(l) ? join(["Waiting on " + plat(l), leaves]) : vtitle(l) + (str(l.to) ? " to " + str(l.to) : "") + " leaves " + (dep !== null ? hhmm(dep) + " (" + inMin(dep, now) + ")" : "soon");
    } else if (almost) {
      m.head = "Arriving at " + (str(l.to) || dest);
      m.sub = join([stops.length > 1 && next >= stops.length - 1 ? "next stop" : "", inMin(eta, now)]);
      if (nextRide) m.note = "Change to " + vtitle(nextRide) + (str(nextRide.to) ? " to " + str(nextRide.to) : "") + (plat(nextRide) ? " · " + plat(nextRide) : "") +
        (num(nextRide.dep) !== null ? " · leaves " + hhmm(nextRide.dep) + (eta !== null && nextRide.dep > eta ? " (" + Math.round((nextRide.dep - eta) / 60) + " min)" : "") : "");
    } else {
      m.head = n + " is on " + vehicle(l);
      m.sub = join([str(l.to) ? "to " + str(l.to) : "", lateWords(late)]);
    }
    // the big time
    var thenP = dest && dest !== str(l.to) && end !== null ? { place: "Then " + dest, time: hhmm(end) } : null;
    if (st === "riding" && eta !== null) {
      m.big = { place: str(l.to), time: hhmm(eta), sub: join([inMin(eta, now), stopsLeft ? plural(stopsLeft, "stop") : ""]), then: thenP };
    } else if (st === "change" && num(l.arr) !== null && str(l.to)) {
      // (the note says where and when it leaves: the big time is where that ride gets to)
      m.big = { place: str(l.to), time: hhmm(l.arr), sub: join(["arrives", vtitle(l)]), then: thenP };
    } else if ((st === "waiting" || st === "change") && dep !== null) {
      m.big = { place: join([vtitle(l) + " leaves" + (str(l.from) && st === "waiting" ? " " + str(l.from) : ""), plat(l)]), time: hhmm(dep), sub: join([inMin(dep, now), lateWords(late)]), then: thenP };
    }
    // the legs
    for (var j = 0; j < legs.length; j++) {
      var g = legs[j], state = st === "arrived" || j < cur ? "done" : j === cur ? "cur" : "next";
      if (g.mode === "walk") m.legs.push({ kind: "walk", text: "🚶" + (j === legs.length - 1 && str(g.to) ? " " + str(g.to) : ""), state: state });
      else if (g.mode === "more") m.legs.push({ kind: "more", text: str(g.to), state: state });
      else m.legs.push({ kind: "ride", text: chipText(g), color: colour(g), state: state });
    }
    m.timeline = timeline(legs, cur, st, s, now, posWords, stops, next, late, dest, end);
    // (2026-12-07) payload v2: the whole trip as its stops (the timeline stays for v1's)
    m.list = v2 ? stopList(legs, cur, st, s, stops, next, dest, end, now, stale, posWords) : null;
    // what NS says about the ride you're on (or wait for): in the note when it says nothing else
    // (else about the next ride, while there's time to do something about it)
    m.noteWarn = false;
    [l, st === "riding" ? nextRide : null].some(function (g) {
      var w = g && st !== "arrived" && v2 && !m.note ? notices(g).filter(function (x) { return x.warn; })[0] : null;
      if (w) { m.note = vtitle(g) + ": " + w.text; m.noteWarn = true; }
      return !!w;
    });
    m.age = st === "arrived" ? null : stale ? { text: (age > 600 ? "last seen " + hhmm(t) + " · the phone may be out of reach" : "last seen " + hhmm(t)), grey: true }
      : { text: ago(age), grey: false };
    m.title = m.head + " · Haltewekker";
    // the map: the ride (and, waiting or at a change, the walk there), every later ride known, the sharer or the vehicle
    var shape = v2 ? decode(s.shape) : [];
    var road = shape.length > 1 ? shape : stops.length > 1 ? stops.map(function (x) { return [x.lon, x.lat]; }) : [];
    var still = st === "waiting" || st === "change";
    var phone = !!pos && (pos.src === "phone" || (!pos.src && still));
    var here = st === "arrived" || !pos ? null : [pos.lon, pos.lat];
    m.pic = num(s.pic) !== null && s.pic >= 1 ? Math.floor(s.pic) : 0;
    m.map = route(legs, cur, road, st, here && phone && still ? here : null);
    shape = m.map.road === road ? shape : m.map.road;
    m.map.pos = here && !(phone && still) ? here : null;
    m.map.person = here && phone && still ? { pos: here, letter: m.face.letter, color: m.face.color } : null;
    m.map.old = !!pos && num(pos.at) !== null && now - pos.at > 120;
    m.map.label = chipText(l);
    m.map.shape = shape;
    m.map.waiting = still;
    m.map.arrived = st === "arrived";
    m.map.stops = stops.map(function (x, k) { return { lon: x.lon, lat: x.lat, done: st === "arrived" || k < next }; });
    if (!m.map.dest && stops.length) m.map.dest = { lon: stops[stops.length - 1].lon, lat: stops[stops.length - 1].lat, name: str(l.to) };
    // (2026-12-07) the haltes, where you get off (named, with when), and when the trip ends
    m.map.haltes = v2 ? haltes(legs, cur, st, stops, next) : [];
    m.map.changes = (m.map.changes || []).map(function (c) { return { pt: c.pt, name: c.name }; });
    m.map.off = null;
    var offH = m.map.haltes.filter(function (x) { return x.k === "off"; })[0];
    if (offH && st !== "arrived" && !(m.map.dest && Math.abs(m.map.dest.lon - offH.lon) < 1e-4 && Math.abs(m.map.dest.lat - offH.lat) < 1e-4)) {
      m.map.off = { lon: offH.lon, lat: offH.lat, name: str(l.to) || str(stops[stops.length - 1].name, 40), sub: join([eta !== null ? "get off " + hhmm(eta) : "get off", nextRide ? "change" : ""]) };
    }
    if (m.map.dest && st !== "arrived" && end !== null && m.map.dest.name === dest) m.map.dest.time = hhmm(end);
    // (a station named next to where you get off or where the trip ends is left to that label)
    [m.map.off, m.map.dest].forEach(function (o) {
      if (!o) return;
      m.map.haltes.concat(m.map.changes.map(function (c) { return { lon: c.pt[0], lat: c.pt[1], ref: c, name: c.name }; })).forEach(function (h) {
        if (h.name && Math.abs(h.lon - o.lon) < 0.02 && Math.abs(h.lat - o.lat) < 0.012) { h.name = ""; if (h.ref) h.ref.name = ""; }
      });
    });
    // (a change where you get off is named once, by the get-off label)
    if (m.map.off) m.map.changes.forEach(function (c) { if (Math.abs(c.pt[0] - m.map.off.lon) < 0.003 && Math.abs(c.pt[1] - m.map.off.lat) < 0.002) c.name = ""; });
    m.map.key = cur + "|" + str(l.line) + "|" + str(l.to);
    return m;
  }

  /// The rest of the trip on the map (pure): the current ride's road (the state's "shape" or stops, else its leg's own),
  /// each later leg's own "shape" when the payload has it (a ride's in its colour, dashed when it's only a straight line
  /// of two points; a walk's as grey dots), the gaps between them dotted (or dashed across a ride with no road), the
  /// change points as rings and the end of the last known leg as the destination. person: the sharer's phone while
  /// waiting or at a change (the walk to the stop starts there).
  function route(legs, cur, road, st, person) {
    var still = st === "waiting" || st === "change";
    var out = { road: road, later: [], walks: [], rings: [], changes: [], dest: null, all: [] };
    if (st === "arrived") { out.all = road.slice(); return out; }
    var end = null, gap = null, last = -1;
    function add(c) { for (var i = 0; i < c.length; i++) out.all.push(c[i]); }
    function apart(p, q) { return Math.abs(p[0] - q[0]) > 1e-5 || Math.abs(p[1] - q[1]) > 1e-5; }
    if (person) { add([person]); end = person; }
    // (waiting or at a change: the walk there first, while it's still to come)
    var first = still && cur > 0 && legs[cur - 1].mode === "walk" && !person ? cur - 1 : cur;
    for (var i = first; i < legs.length; i++) {
      var g = legs[i], ride = isRide(g);
      if (!ride && g.mode !== "walk") continue;
      var geo = i === cur && road.length > 1 ? road : decode(g.shape);
      if (i === cur && geo.length > 1) out.road = road = geo;
      if (geo.length < 2) { if (ride && !gap) gap = g; continue; }
      var a = geo[0];
      if (end && apart(end, a)) {
        if (gap) out.later.push({ coords: [end, a], color: colour(gap), dashed: true });
        else out.walks.push([end, a]);
      }
      if (ride && (i > cur || still)) out.rings.push(a);
      if (ride && i > cur) out.changes.push({ pt: a, name: str(g.from, 40) });
      if (!ride) out.walks.push(geo);
      else if (i > cur) out.later.push({ coords: geo, color: colour(g), dashed: geo.length === 2 });
      add(geo);
      end = geo[geo.length - 1]; gap = null; last = i;
    }
    if (last >= 0) out.dest = { lon: end[0], lat: end[1], name: str(legs[last].to) };
    return out;
  }

  /// The whole trip, top to bottom: {time, title, sub, kind: "done" | "now" | "next"}.
  function timeline(legs, cur, st, s, now, posWords, stops, next, late, dest, end) {
    var out = [], arrived = st === "arrived", rides = [];
    for (var i = 0; i < legs.length; i++) if (isRide(legs[i])) rides.push(i);
    function tm(x) { return num(x) !== null ? hhmm(x) : ""; }
    for (var j = 0; j < rides.length; j++) {
      var k = rides[j], l = legs[k];
      var done = arrived || k < cur || (k === cur && st === "riding");
      if (!arrived && k === cur && (st === "waiting" || st === "change")) {
        var p = plat(l);
        out.push({ time: "now", kind: "now", title: p ? "Waiting " + (isTrain(l) ? "on " : "at ") + p : (j === 0 ? "Waiting at " : "Changing at ") + (str(l.from) || "the stop"),
          sub: join([vtitle(l) + (str(l.to) ? " to " + str(l.to) : "") + " leaves " + (num(l.dep) !== null ? inMin(l.dep, now) : "soon"), lateWords(num(s.late) !== null ? s.late : l.late)]) });
      } else if (j === 0) {
        out.push({ time: tm(l.dep), kind: done ? "done" : "next", title: str(l.from) || "Start", sub: (done ? "got on " : "gets on ") + vehicle(l) });
      } else {
        out.push({ time: tm(l.dep), kind: done ? "done" : "next", title: vtitle(l) + (str(l.to) ? " to " + str(l.to) : ""), sub: join([str(l.from), plat(l), seat(l)]) });
      }
      if (!arrived && k === cur && st === "riding") {
        var nx = stops.length ? str(stops[next].name) : "";
        out.push({ time: "now", kind: "now", title: cap("on " + vehicle(l)), sub: join([nx, lateWords(late), posWords]) });
      }
      var nr = j + 1 < rides.length ? rides[j + 1] : -1;
      if (nr >= 0) {
        var w = legs[nr - 1].mode === "walk" ? legs[nr - 1] : null, n2 = legs[nr];
        var off = arrived || cur >= nr || cur > k;
        var wm = w ? num(w.mins) || (num(w.arr) !== null && num(w.dep) !== null ? Math.max(1, Math.round((w.arr - w.dep) / 60)) : 0) : 0;
        var to = plat(n2) ? " to " + plat(n2) : "";
        out.push({ time: tm(l.arr), kind: off ? "done" : "next", title: str(l.to),
          sub: off ? join(["got off", wm ? "walking to " + (plat(n2) || str(n2.from) || "the next stop") : ""]) : join(["change", wm ? "walk " + wm + " min" + to : to.slice(1)]) });
      } else if (legs[legs.length - 1].mode === "more") {
        if (str(l.to) && str(l.to) !== dest) out.push({ time: tm(l.arr), kind: arrived ? "done" : "next", title: str(l.to), sub: arrived ? "got off" : "gets off" });
      }
    }
    var lastL = legs[legs.length - 1];
    var walkEnd = lastL.mode === "walk" ? num(lastL.mins) || (num(lastL.arr) !== null && num(lastL.dep) !== null ? Math.max(1, Math.round((lastL.arr - lastL.dep) / 60)) : 0) : 0;
    if (dest) out.push({ time: arrived ? tm(s.eta) : tm(end), kind: arrived ? "done" : "next", title: dest,
      sub: arrived ? "arrived" : lastL.mode === "more" ? "there around " + tm(end) : join(["arrives", walkEnd ? walkEnd + " min walk" : ""]) });
    return out;
  }

  // MARK: the card
  function $(id) { return D.getElementById(id); }
  function text(id, t) { var e = $(id); e.textContent = t || ""; e.hidden = !t; return e; }
  function el(tag, cls, t) { var e = D.createElement(tag); if (cls) e.className = cls; if (t) e.textContent = t; return e; }
  function setCol(c) { try { D.documentElement.style.setProperty("--col", c); } catch (e) {} }

  // MARK: (2026-11-30) the level meter by "Listening now": five bars, each on its own rhythm (a new height every
  // 110–190 ms, eased by the CSS), the low ones reaching higher, now and then all of them on a beat. Still with reduced
  // motion, while the song may be old, and while the card or the page is hidden.
  var EQ_PEAK = [1, 0.85, 0.95, 0.7, 0.6], EQ_REST = [0.55, 0.8, 0.45, 0.65, 0.35];
  var eqBars = [], eqTimer = null, eqOn = false, eqNext = [0, 0, 0, 0, 0], eqBeat = 0;
  function eqSetup() {
    var e = $("eq");
    if (!e || eqBars.length) return;
    e.textContent = "";
    for (var i = 0; i < 5; i++) { var b = el("i"); b.style.transform = "scaleY(" + EQ_REST[i] + ")"; e.appendChild(b); eqBars.push(b); }
  }
  function eqStep() {
    eqTimer = null;
    if (!eqOn || D.visibilityState === "hidden") return;
    var t = Date.now(), beat = t >= eqBeat;
    if (beat) eqBeat = t + 1400 + Math.random() * 2600;
    for (var i = 0; i < eqBars.length; i++) {
      if (!beat && t < eqNext[i]) continue;
      var h = beat ? EQ_PEAK[i] * (0.85 + Math.random() * 0.15) : 0.12 + Math.pow(Math.random(), 1.4) * EQ_PEAK[i];
      eqBars[i].style.transform = "scaleY(" + h.toFixed(2) + ")";
      eqNext[i] = t + 110 + Math.random() * 80 + (beat ? 120 : 0);
    }
    eqTimer = setTimeout(eqStep, 40);
  }
  function eqRun() {
    var want = eqOn && !reduce && D.visibilityState !== "hidden";
    if (want && !eqTimer) eqTimer = setTimeout(eqStep, 40);
    if (!want) {
      if (eqTimer) { clearTimeout(eqTimer); eqTimer = null; }
      for (var i = 0; i < eqBars.length; i++) eqBars[i].style.transform = "scaleY(" + EQ_REST[i] + ")";
    }
  }

  function drawCard(m) {
    var f = $("face");
    f.style.background = m.face.color;
    if (pic) { if (!f.firstChild || f.firstChild.tagName !== "IMG" || f.firstChild.src !== pic) { f.textContent = ""; var fi = el("img"); fi.alt = ""; fi.src = pic; f.appendChild(fi); } }
    else f.textContent = m.face.letter;
    var eb = $("eyebrow"); eb.textContent = m.eyebrow.text; eb.className = "eyebrow " + m.eyebrow.cls;
    text("head", m.head); text("sub", m.sub);
    D.title = m.title;
    setCol(m.col);
    var a = $("age");
    if (m.age) { a.hidden = false; $("ageText").textContent = m.age.text; $("ageDot").className = m.age.grey ? "dot grey" : "dot"; } else a.hidden = true;
    var mu = $("music");
    var playing = !!m.music && !m.music.old;
    if (playing !== eqOn) { eqOn = playing; eqSetup(); eqRun(); }
    if (m.music) {
      mu.hidden = false;
      $("lisText").textContent = m.music.old ? "Last played" : "Listening now";
      $("muTitle").textContent = m.music.title; $("muSub").textContent = m.music.sub;
      var ag = $("muAge"); ag.hidden = !m.music.ago; ag.textContent = m.music.ago;
      var o = $("muOpen"); o.hidden = !m.music.url; if (m.music.url) o.href = m.music.url;
      var c = $("cover");
      if (m.music.cover && c.getAttribute && c.getAttribute("data-src") !== m.music.cover) {
        c.textContent = "";
        var img = el("img"); img.alt = ""; img.referrerPolicy = "no-referrer"; img.src = m.music.cover;
        c.appendChild(img); c.setAttribute("data-src", m.music.cover);
      } else if (!m.music.cover) { c.textContent = "♪"; if (c.setAttribute) c.setAttribute("data-src", ""); }
    } else mu.hidden = true;
    var b = $("big");
    if (m.big) {
      b.hidden = false;
      text("bigPlace", m.big.place); $("bigTime").textContent = m.big.time; text("bigSub", m.big.sub);
      var th = $("then"); th.hidden = !m.big.then;
      if (m.big.then) { $("thenPlace").textContent = m.big.then.place; $("thenTime").textContent = m.big.then.time; }
    } else b.hidden = true;
    text("note", m.note).className = m.noteWarn ? "note warn" : "note";
    var lg = $("legs"); lg.textContent = ""; lg.hidden = m.legs.length < 2;
    for (var i = 0; i < m.legs.length; i++) {
      var g = m.legs[i];
      if (i > 0) lg.appendChild(el("span", "", "→"));
      if (g.kind === "ride") { var ch = el("span", "chip " + g.state, g.text); ch.style.background = g.color; ch.style.color = ink(g.color); lg.appendChild(ch); }
      else lg.appendChild(el("span", g.state === "done" ? "done" : "", g.text));
    }
    drawList(m.list);
    var tl = $("tl"); tl.textContent = ""; tl.hidden = !m.timeline.length || !!m.list;
    for (var k = 0; !m.list && k < m.timeline.length; k++) {
      var it = m.timeline[k], li = el("li", it.kind), body = el("div");
      li.appendChild(el("span", "tm", it.time)); li.appendChild(el("span", "pt"));
      body.appendChild(el("div", "ti", it.title)); if (it.sub) body.appendChild(el("div", "su", it.sub));
      li.appendChild(body); tl.appendChild(li);
    }
    drawMessages(m);
  }

  // MARK: (2026-12-07) the stop list's rows. Drawn again only when they change (a fold keeps its place and the focus);
  // a fold opens and closes in place.
  /// The text colour on a line's colour: white or near-black, whichever reads better (WCAG contrast).
  function ink(hex) {
    var m = /^#?([0-9A-Fa-f]{6})$/.exec(hex || "");
    if (!m) return "#fff";
    var v = parseInt(m[1], 16), c = [(v >> 16) & 255, (v >> 8) & 255, v & 255].map(function (x) { x /= 255; return x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4); });
    var L = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
    return (1.05 / (L + 0.05)) >= ((L + 0.05) / 0.0584) ? "#fff" : "#14171A";
  }
  var folds = {}, listSig = "";
  function railEl(where, r) {
    var e = el("span", "rail " + where);
    if (!r) return e;
    if (r === "dots") { e.className += " dots"; return e; }
    var soon = r.charAt(r.length - 1) === "~";
    e.style.borderLeftColor = soon ? r.slice(0, -1) : r;
    if (soon) e.className += " soon";
    return e;
  }
  function said(r) {
    var what = r.k === "fold" ? "" : r.tag ? r.tag + " at " + r.title : r.k === "now" ? "Now: " + r.title : r.title;
    return join([what, r.sub, r.time && r.time !== "now" ? r.time : "", r.late ? r.late.slice(1) + " min late" : "", r.right, r.strike ? "cancelled" : ""]).split(" · ").join(", ");
  }
  function foldWords(r, open) { var w = open && r.alt ? r.alt : r; return { title: w.title, sub: w.sub, right: w.right }; }
  function foldAria(r, open, names) {
    var what = r.n === 1 ? "the passed stop" : "the " + r.n + " passed stops";
    if (r.key.charAt(0) === "p") return (open ? "Hide " : "Show ") + what + (!open && names ? ": " + names : "");
    return (open ? "Hide the stops from " : "Show the " + r.n + " stops from ") + r.title.replace(" → ", " to ");
  }
  function rowEl(r, names) {
    var li = el("li", "li"), inner = el("div", "lin"), fold = r.k === "fold";
    li.setAttribute("data-fold", r.fold);
    var ri = el(fold ? "button" : "div", "ri k-" + r.k + (r.dim ? " dim" : "") + (r.strike ? " strike" : "") + (r.warn ? " warn" : ""));
    ri.appendChild(railEl("t", r.rt)); ri.appendChild(railEl("b", r.rb));
    var tmE = el("span", "tm");
    if (r.chip && r.k === "head") { var ch = el("span", "chip", r.chip); ch.style.background = r.col; ch.style.color = ink(r.col); tmE.appendChild(ch); }
    else tmE.appendChild(el("span", "", r.time));
    if (r.late) tmE.appendChild(el("span", "lt", r.late));
    ri.appendChild(tmE);
    ri.appendChild(el("span", "ptc"));
    if (r.pt !== "none" && r.k !== "head") {
      var pt = el("span", "pt pt-" + r.pt, r.pt === "now" ? r.chip : r.pt === "change" ? "⇄" : "");
      if (r.pt === "now" || r.pt === "off") { pt.style.background = r.col; pt.style.color = ink(r.col); }
      ri.appendChild(pt);
    }
    var bd = el("span", "bd"), ti = el("span", "ti"), su = el("span", "su" + (r.warn ? " warn" : ""));
    if (r.k === "cancel") ti.appendChild(el("span", "ban", r.title)); else ti.textContent = r.title;
    if (r.tag) su.appendChild(el("span", "tag", r.tag));
    if (r.sub) su.appendChild(el("span", "", r.sub));
    bd.appendChild(ti); bd.appendChild(su); ri.appendChild(bd);
    var rt = el("span", "rt" + (r.green ? " go" : ""));
    var rtx = el("span", "", r.right); rt.appendChild(rtx);
    if (fold) rt.appendChild(el("span", "chev"));
    ri.appendChild(rt);
    if (fold) {
      ri.type = "button";
      ri.setAttribute("data-key", r.key);
      ri.addEventListener("click", function () { folds[r.key] = !folds[r.key]; applyFolds(); });
      ri._r = r; ri._names = names; ri._ti = ti; ri._su = su; ri._rt = rtx;
    } else {
      // (the row's words in one sentence for a screen reader; the columns are for the eye)
      for (var c = 0; c < ri.children.length; c++) ri.children[c].setAttribute("aria-hidden", "true");
      ri.appendChild(el("span", "vh", said(r)));
    }
    inner.appendChild(ri); li.appendChild(inner);
    return li;
  }
  function applyFolds() {
    var ol = $("sl");
    for (var i = 0; i < ol.children.length; i++) {
      var li = ol.children[i], f = li.getAttribute("data-fold"), ri = li.children[0] && li.children[0].children[0];
      li.className = f && !folds[f] ? "li shut" : "li";
      if (f) li.setAttribute("aria-hidden", folds[f] ? "false" : "true");
      if (ri && ri._r) {
        var open = !!folds[ri._r.key], w = foldWords(ri._r, open);
        ri.className = "ri k-fold" + (ri._r.dim ? " dim" : "") + (ri._r.strike ? " strike" : "") + (open ? " open" : "");
        ri._ti.textContent = w.title; ri._rt.textContent = w.right;
        ri._su.textContent = w.sub;
        ri.setAttribute("aria-expanded", open ? "true" : "false");
        ri.setAttribute("aria-label", foldAria(ri._r, open, ri._names));
      }
    }
  }
  function drawList(L) {
    var sec = $("stops"), ol = $("sl");
    if (!L || !L.rows.length) { sec.hidden = true; if (listSig) { ol.textContent = ""; listSig = ""; } return; }
    sec.hidden = false;
    $("stopsSub").textContent = L.sub;
    var sig = JSON.stringify(L.rows);
    if (sig === listSig) return;
    listSig = sig;
    var focused = "";
    try { focused = D.activeElement && D.activeElement.getAttribute ? D.activeElement.getAttribute("data-key") || "" : ""; } catch (e) {}
    ol.textContent = "";
    var names = {};
    L.rows.forEach(function (r) { if (r.fold && r.k === "stop") (names[r.fold] = names[r.fold] || []).push(r.title); });
    L.rows.forEach(function (r) {
      var nm = names[r.key] || [];
      ol.appendChild(rowEl(r, nm.length > 1 ? nm.slice(0, -1).join(", ") + " and " + nm[nm.length - 1] : nm.join("")));
    });
    applyFolds();
    if (focused) { try { var b = ol.querySelector('[data-key="' + focused + '"]'); if (b) b.focus(); } catch (e) {} }
  }

  function hideAll() {
    ["sub", "big", "note", "legs", "tl", "stops", "msg", "sfoot", "music", "age"].forEach(function (id) { $(id).hidden = true; });
    $("openApp").hidden = true;
  }
  function ended(t, badge, cls) {
    over = true;
    clearTimeout(timer); clearInterval(ticker);
    hideAll();
    var eb = $("eyebrow"); eb.textContent = badge || "Ended"; eb.className = "eyebrow " + (cls || "grey");
    text("head", t);
    $("face").textContent = "·";
    mapClear();
  }
  // No key (or a broken one): not "Ended" while the trip is still shared. One look at the relay says which it is.
  function missingKey() {
    ended("This link is missing its key. Ask for the link again (all of it, with the part after the #).", "Key missing", "warn");
    text("sub", "Some apps cut a link short. In Haltewekker, “Copy link” gives the whole link to paste.");
    if (!/^[A-Za-z0-9_-]{22}$/.test(token)) return;
    fetch("/live/v1/get?t=" + encodeURIComponent(token), { cache: "no-store" }).then(function (r) {
      if (r.status === 404 || r.status === 410) { forget(); ended("This link has ended"); }
    }, function () {});
  }

  // MARK: messages (locked with the link's key; the relay only passes them on)
  var CHIPS = ["👋 On my way", "I’m at the station", "Running late", "Call me"];
  function sentList() { try { var a = JSON.parse(getItem("hw-live-sent:" + token) || "[]"); return Array.isArray(a) ? a : []; } catch (e) { return []; } }
  function seal(obj, aad) {
    var iv = crypto.getRandomValues(new Uint8Array(12));
    return crypto.subtle.encrypt({ name: "AES-GCM", iv: iv, additionalData: new TextEncoder().encode(aad + token), tagLength: 128 }, key,
      new TextEncoder().encode(JSON.stringify(obj))).then(function (ct) {
      var c = new Uint8Array(ct), out = new Uint8Array(13 + c.length);
      out[0] = 1; out.set(iv, 1); out.set(c, 13);
      return toB64u(out);
    });
  }
  function open(data, aad) {
    var box = b64u(data || "");
    if (!box || box.length < 29 || box[0] !== 1) return Promise.reject(new Error("bad box"));
    return crypto.subtle.decrypt({ name: "AES-GCM", iv: box.slice(1, 13), additionalData: new TextEncoder().encode(aad + token), tagLength: 128 },
      key, box.slice(13)).then(function (p) { return JSON.parse(new TextDecoder().decode(p)); });
  }
  function drawMessages(m) {
    var box = $("msg");
    box.hidden = !m.msgs || over;
    $("sfoot").hidden = box.hidden;
    if (box.hidden) return;
    $("msgHead").textContent = "Send " + (m.name === "Your friend" ? "your friend" : m.name) + " a message";
    var ul = $("sent"); ul.textContent = "";
    var all = sentList().map(function (x) { return { at: x.at, text: x.text, mine: true, seq: x.seq }; });
    for (var q in replies) if (replies[q]) all.push({ at: replies[q].at, text: replies[q].text, mine: false });
    all.sort(function (a, b) { return a.at - b.at; });
    all.slice(-12).forEach(function (x) {
      var li = el("li", x.mine ? "" : "them", x.text);
      li.appendChild(el("span", "small", x.mine ? (x.seq <= seen ? "Seen ✓✓" : "Sent " + hhmm(x.at) + " ✓") : m.name + " · " + hhmm(x.at)));
      ul.appendChild(li);
    });
  }
  function info(t) { text("msgInfo", t); }
  function send() {
    var ta = $("msgText"), t = str(ta.value, 280), from = str($("msgName").value, 40);
    if (!t || sending || !key) return;
    sending = true; $("msgSend").disabled = true;
    setItem("hw-live-name:" + token, from);
    var at = Math.floor(Date.now() / 1000);
    seal({ from: from, fromKind: "web", text: t, at: at }, "hw-live-msg-v1\n").then(function (data) {
      return fetch("/live/v1/msg?t=" + encodeURIComponent(token), { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ data: data }) });
    }).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (j) {
        if (r.ok && j.seq) {
          var list = sentList().concat([{ seq: j.seq, at: j.at || at, text: t }]).slice(-20);
          setItem("hw-live-sent:" + token, JSON.stringify(list));
          ta.value = ""; info("");
        } else if (r.status === 429) info(j.error === "full" ? "This trip can’t take more messages." : "Wait a few seconds before sending another.");
        else if (r.status === 404 || r.status === 410) info("The live trip has ended.");
        else info("Couldn’t send it. Try again.");
      });
    }).catch(function () { info("Couldn’t send it. Check your connection."); }).then(function () {
      sending = false; $("msgSend").disabled = false;
      if (model) drawMessages(model);
    });
  }
  function setupMessages() {
    var chips = $("chips");
    CHIPS.forEach(function (c) {
      var b = el("button", "", c); b.type = "button";
      b.addEventListener("click", function () { $("msgText").value = c; try { $("msgText").focus(); } catch (e) {} });
      chips.appendChild(b);
    });
    $("msgName").value = getItem("hw-live-name:" + token);
    $("msgSend").addEventListener("click", send);
  }
  function takeReplies(list) {
    if (!Array.isArray(list)) return;
    list.forEach(function (r) {
      if (!r || replies[r.seq] !== undefined || typeof r.data !== "string") return;
      replies[r.seq] = null;
      open(r.data, "hw-live-reply-v1\n").then(function (o) {
        var t = str(o && o.text, 280);
        if (t) { replies[r.seq] = { text: t, at: num(o.at) || r.at }; if (model) drawMessages(model); }
      }, function () {});
    });
  }

  // MARK: the map (only when MapLibre loaded and the browser can draw it)
  var M = null, ready = false, vMark = null, dMark = null, pMark = null, oMark = null, cMarks = [], cKey = "", shown = null, target = null, anim = 0, follow = true, framedKey = "", road = [], col = "#E0632E";
  var SRC = ["walk", "later", "rest", "done", "rings", "haltes", "hlabels"];
  function fc(f) { return { type: "FeatureCollection", features: f || [] }; }
  function mapInit() {
    var ml = W.maplibregl;
    if (!ml || !ml.Map) { D.body.className += " nomap"; return; }
    try {
      M = new ml.Map({ container: "map", style: TILES + "/styles/dark", center: [5.3, 51.6], zoom: 8, attributionControl: false,
        dragRotate: false, pitchWithRotate: false, touchPitch: false, fadeDuration: reduce ? 0 : 300 });
    } catch (e) { M = null; D.body.className += " nomap"; return; }
    try { M.touchZoomRotate.disableRotation(); M.addControl(new ml.AttributionControl({ compact: true }), W.innerWidth >= 900 ? "bottom-right" : "top-left"); } catch (e) {}
    M.on("load", function () {
      SRC.forEach(function (id) { M.addSource(id, { type: "geojson", data: fc() }); });
      var round = { "line-cap": "round", "line-join": "round" };
      // walks: grey dots; later rides: their own colour, fainter (dashed where the road isn't known)
      M.addLayer({ id: "walk", type: "line", source: "walk", layout: round, paint: { "line-color": "#A3ABB3", "line-width": 4, "line-dasharray": [0, 2] } });
      M.addLayer({ id: "later", type: "line", source: "later", layout: round, filter: ["!", ["get", "dashed"]],
        paint: { "line-color": ["get", "color"], "line-width": 5, "line-opacity": 0.6 } });
      M.addLayer({ id: "laterDash", type: "line", source: "later", layout: { "line-join": "round" }, filter: ["get", "dashed"],
        paint: { "line-color": ["get", "color"], "line-width": 4, "line-opacity": 0.6, "line-dasharray": [2, 2] } });
      M.addLayer({ id: "rest", type: "line", source: "rest", layout: round, paint: { "line-color": col, "line-width": 6, "line-opacity": 0.45 } });
      M.addLayer({ id: "done", type: "line", source: "done", layout: round, paint: { "line-color": col, "line-width": 6 } });
      // (2026-12-07) the haltes: passed small and dim, to come white rings (an intercity's a little bigger), where you
      // get off bigger in the ride's colour; the changes as big rings (with their badge, a marker)
      M.addLayer({ id: "rings", type: "circle", source: "rings", paint: { "circle-radius": 8, "circle-color": "#111316", "circle-stroke-width": 3,
        "circle-stroke-color": "#F2F4F5" } });
      var K = ["get", "k"];
      M.addLayer({ id: "haltes", type: "circle", source: "haltes", paint: {
        "circle-radius": ["match", K, "passed", 3.5, "off", 10, ["case", ["get", "big"], 6, 5]],
        "circle-color": ["match", K, "passed", "#6B7280", "off", ["get", "col"], "#111316"],
        "circle-stroke-width": ["match", K, "passed", 1.5, "off", 3, ["case", ["get", "big"], 2.5, 2]],
        "circle-stroke-color": ["match", K, "passed", "#111316", "#F2F4F5"] } });
      // names: big stations and changes only, never one over another (MapLibre leaves those out)
      M.addLayer({ id: "hlabels", type: "symbol", source: "hlabels", layout: { "text-field": ["get", "name"], "text-font": ["Noto Sans Bold"],
        "text-size": 12, "text-anchor": "bottom", "text-offset": [0, -1.1], "text-max-width": 10, "text-padding": 4 },
        paint: { "text-color": "#F2F4F5", "text-halo-color": "#000000", "text-halo-width": 1.6, "text-halo-blur": 0.6 } });
      ready = true;
      // (the credits folded to their (i), not over the card's top)
      try { var at = D.querySelector(".maplibregl-ctrl-attrib"); if (at) at.classList.remove("maplibregl-compact-show"); } catch (e) {}
      // (framed again once the map has its size)
      framedKey = "";
      if (model) drawMap(model.map);
    });
    // (2026-11-30) the button, as the app's: an outlined arrow when you moved the map, filled while it follows; a tap
    // frames the trip again and follows
    var rc = $("recentre");
    rc.hidden = false;
    function followed(on) { follow = on; rc.className = on ? "ghost on" : "ghost"; rc.setAttribute("aria-pressed", on ? "true" : "false"); }
    followed(true);
    M.on("dragstart", function () { followed(false); });
    rc.addEventListener("click", function () { followed(true); framedKey = ""; if (model) drawMap(model.map); });
    if (W.addEventListener) W.addEventListener("resize", function () { if (follow) { framedKey = ""; if (model) drawMap(model.map); } });
  }
  function mapClear() {
    if (vMark) { vMark.remove(); vMark = null; }
    if (dMark) { dMark.remove(); dMark = null; }
    if (pMark) { pMark.remove(); pMark = null; }
    if (oMark) { oMark.remove(); oMark = null; }
    cMarks.forEach(function (x) { x.remove(); }); cMarks = []; cKey = "";
    if (ready) SRC.forEach(function (id) { M.getSource(id).setData(fc()); });
  }
  function lineF(c, props) { return { type: "Feature", properties: props || {}, geometry: { type: "LineString", coordinates: c } }; }
  function line(c) { return fc(c.length > 1 ? [lineF(c)] : []); }
  function drawRoad(p, mm) {
    if (!ready) return;
    var parts = mm.waiting ? [[], road] : mm.arrived || !p ? (mm.arrived ? [road, []] : [[], road]) : split(road, p);
    M.getSource("done").setData(line(parts[0]));
    M.getSource("rest").setData(line(parts[1]));
  }
  // (2026-12-07) the map has its own place now: room for the button above and the card's rounded top below
  function padding() {
    return W.innerWidth >= 900 ? { top: 60, bottom: 60, left: 60, right: 60 } : { top: 64, bottom: 48, left: 36, right: 36 };
  }
  function glide() {
    cancelAnimationFrame(anim);
    if (!shown || !target) return;
    var a = shown.slice(), b = target, t0 = Date.now(), dur = 10000, lastRoad = 0;
    function step() {
      var f = Math.min(1, (Date.now() - t0) / dur);
      shown = [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
      vMark.setLngLat(shown);
      if (Date.now() - lastRoad > 400 || f === 1) { lastRoad = Date.now(); drawRoad(shown, model.map); }
      if (f < 1) anim = requestAnimationFrame(step);
    }
    anim = requestAnimationFrame(step);
  }
  function far(a, b) { return Math.abs(a[0] - b[0]) > 0.05 || Math.abs(a[1] - b[1]) > 0.05; }
  function personEl(e, p) {
    e.style.background = p.color;
    if (pic) {
      if (!e.firstChild || e.firstChild.tagName !== "IMG" || e.firstChild.src !== pic) { e.textContent = ""; var im = el("img"); im.alt = ""; im.src = pic; e.appendChild(im); }
    } else e.textContent = p.letter;
  }
  function drawMap(mm) {
    if (!M || !mm) return;
    road = mm.road || [];
    var ml = W.maplibregl;
    if (ready) {
      if (col !== model.col) {
        col = model.col;
        M.setPaintProperty("rest", "line-color", col); M.setPaintProperty("done", "line-color", col);
      }
      var hs = mm.haltes || [];
      M.getSource("haltes").setData(fc(hs.map(function (x) {
        return { type: "Feature", properties: { k: x.k, big: x.big, col: x.col }, geometry: { type: "Point", coordinates: [x.lon, x.lat] } }; })));
      var names = hs.filter(function (x) { return x.name; }).map(function (x) { return { name: x.name, pt: [x.lon, x.lat] }; }).concat(mm.changes || []);
      M.getSource("hlabels").setData(fc(names.filter(function (x) { return x.name; }).map(function (x) {
        return { type: "Feature", properties: { name: x.name }, geometry: { type: "Point", coordinates: x.pt } }; })));
      M.getSource("later").setData(fc(mm.later.map(function (x) { return lineF(x.coords, { color: x.color, dashed: x.dashed }); })));
      M.getSource("walk").setData(fc(mm.walks.map(function (c) { return lineF(c); })));
      M.getSource("rings").setData(fc(mm.rings.map(function (c) { return { type: "Feature", properties: {}, geometry: { type: "Point", coordinates: c } }; })));
    }
    if (mm.dest) {
      if (!dMark) {
        var w = el("div", "destw"), lb = el("div", "lbl");
        w.appendChild(el("div", "dest")); w.appendChild(lb);
        dMark = new ml.Marker({ element: w }).setLngLat([mm.dest.lon, mm.dest.lat]).addTo(M);
      }
      dMark.setLngLat([mm.dest.lon, mm.dest.lat]);
      var dl = dMark.getElement().lastChild;
      dl.textContent = mm.dest.name;
      if (mm.dest.time) dl.appendChild(el("small", "", mm.dest.time));
    } else if (dMark) { dMark.remove(); dMark = null; }
    // where you get off: named, with when, on the dot's left
    if (mm.off) {
      if (!oMark) oMark = new ml.Marker({ element: el("div", "offl"), anchor: "right", offset: [-16, 0] }).setLngLat([mm.off.lon, mm.off.lat]).addTo(M);
      oMark.setLngLat([mm.off.lon, mm.off.lat]);
      var oe = oMark.getElement();
      oe.textContent = mm.off.name; oe.appendChild(el("small", "", mm.off.sub));
    } else if (oMark) { oMark.remove(); oMark = null; }
    // a change: a small badge on its ring
    var ck = JSON.stringify(mm.changes || []);
    if (ck !== cKey) {
      cKey = ck;
      cMarks.forEach(function (x) { x.remove(); }); cMarks = [];
      (mm.changes || []).forEach(function (c) {
        cMarks.push(new ml.Marker({ element: el("div", "badge", "⇄"), anchor: "bottom-left", offset: [4, -6] }).setLngLat(c.pt).addTo(M));
      });
    }
    // the sharer (waiting, or at a change): a dot with their picture or initial
    if (mm.person) {
      if (!pMark) { var pw = el("div", "mew"); pw.appendChild(el("div", "me")); pMark = new ml.Marker({ element: pw }).setLngLat(mm.person.pos).addTo(M); }
      pMark.setLngLat(mm.person.pos);
      personEl(pMark.getElement().firstChild, mm.person);
    } else if (pMark) { pMark.remove(); pMark = null; }
    if (mm.pos) {
      if (!vMark) { var vw = el("div", "mkw"); vw.appendChild(el("div", "mk")); vMark = new ml.Marker({ element: vw }).setLngLat(mm.pos).addTo(M); }
      var e = vMark.getElement().firstChild; e.textContent = mm.label; e.className = mm.old ? "mk old" : "mk"; e.style.background = model.col; e.style.color = ink(model.col);
      target = mm.pos;
      if (!shown || reduce || far(shown, target) || D.visibilityState === "hidden") { shown = target.slice(); vMark.setLngLat(shown); drawRoad(shown, mm); }
      else glide();
    } else {
      if (vMark) { vMark.remove(); vMark = null; }
      shown = null; target = null;
      drawRoad(null, mm);
    }
    // framing: again for a new ride (or on the button): riding, the vehicle, the rest of its road and where the trip
    // ends; else the rest of the trip with the sharer. (2026-11-30) only real points near it, the padding never more
    // than the map, never further out than zoom 7; then it follows gently
    var pts = framePoints(mm, shown || mm.pos);
    if (!pts.length) return;
    if (framedKey !== mm.key && follow) {
      framedKey = mm.key;
      frame(pts, mm.pos);
    } else if (follow && mm.pos) {
      var pp = M.project(mm.pos), pd = padding(), cw = M.getContainer().clientWidth, chh = M.getContainer().clientHeight;
      if (pp.x < pd.left || pp.x > cw - pd.right || pp.y < pd.top || pp.y > chh - pd.bottom) M.easeTo({ center: mm.pos, padding: pd, duration: reduce ? 0 : 1200 });
    }
  }
  function frame(pts, focus) {
    var ml = W.maplibregl, pd = padding(), c = M.getContainer(), cw = c.clientWidth || W.innerWidth || 390, chh = c.clientHeight || W.innerHeight || 800;
    // (a padding over the map's size makes MapLibre give up and leave the camera where it was)
    var sy = Math.min(1, Math.max(0, chh - 120) / Math.max(1, pd.top + pd.bottom)), sx = Math.min(1, Math.max(0, cw - 80) / Math.max(1, pd.left + pd.right));
    pd = { top: Math.round(pd.top * sy), bottom: Math.round(pd.bottom * sy), left: Math.round(pd.left * sx), right: Math.round(pd.right * sx) };
    var dur = reduce ? 0 : 800;
    if (pts.length === 1) { M.easeTo({ center: pts[0], zoom: 14, padding: pd, duration: dur }); return; }
    var b = new ml.LngLatBounds(pts[0], pts[0]);
    pts.forEach(function (p) { b.extend(p); });
    // (MapLibre adds the padding an earlier easeTo left on the map to the one asked for: twice the sheet's height can't
    // fit, and it then leaves the camera where it was, the whole country. So none is left first.)
    try { M.setPadding({ top: 0, bottom: 0, left: 0, right: 0 }); } catch (e) {}
    var cam = null;
    try { cam = M.cameraForBounds(b, { padding: pd, maxZoom: 15 }); } catch (e) { cam = null; }
    // (cameraForBounds' centre already allows for the padding: fitBounds takes it as it is)
    if (cam && isFinite(cam.zoom) && cam.zoom >= MIN_FRAME_ZOOM) M.fitBounds(b, { padding: pd, maxZoom: 15, duration: dur });
    else M.easeTo({ center: focus || b.getCenter(), zoom: cam && isFinite(cam.zoom) ? MIN_FRAME_ZOOM : 11, padding: pd, duration: dur });
  }
  var MIN_FRAME_ZOOM = 7;
  /// The points to frame (pure): riding with a position, it, the rest of its road and the trip's end; else the rest of
  /// the trip, the sharer and the vehicle. Only real places (not 0,0) within 250 km of the first one that matters.
  function framePoints(mm, at) {
    var pts;
    if (at && !mm.waiting && !mm.arrived && (mm.road || []).length > 1) {
      pts = split(mm.road, at)[1].slice();
      pts.push(at);
      if (mm.dest) pts.push([mm.dest.lon, mm.dest.lat]);
    } else {
      pts = (mm.all || []).slice();
      if (mm.pos) pts.push(mm.pos);
      if (mm.person) pts.push(mm.person.pos);
    }
    var ok = pts.filter(function (p) {
      return p && isFinite(p[0]) && isFinite(p[1]) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 90 && (Math.abs(p[0]) > 0.01 || Math.abs(p[1]) > 0.01);
    });
    var a = at && isFinite(at[0]) ? at : ok[0];
    if (!a) return [];
    var k = Math.cos(a[1] * Math.PI / 180);
    return ok.filter(function (p) { var dx = (p[0] - a[0]) * k, dy = p[1] - a[1]; return Math.sqrt(dx * dx + dy * dy) * 111 < 250; });
  }

  // MARK: the sharer's picture (locked with the link's key, AAD "hw-live-face-v1\n" + token; fetched once per "pic")
  var pic = "", picV = 0;
  function loadPic(v) {
    if (!v || v === picV || !key) return;
    picV = v;
    fetch("/live/v1/face?t=" + encodeURIComponent(token) + "&v=" + v).then(function (r) {
      if (!r.ok) throw new Error("no picture");
      return r.arrayBuffer();
    }).then(function (buf) {
      var box = new Uint8Array(buf);
      if (box.length < 29 || box[0] !== 1) throw new Error("bad box");
      return crypto.subtle.decrypt({ name: "AES-GCM", iv: box.slice(1, 13), additionalData: new TextEncoder().encode("hw-live-face-v1\n" + token), tagLength: 128 },
        key, box.slice(13));
    }).then(function (jpg) {
      var u = URL.createObjectURL(new Blob([jpg], { type: "image/jpeg" }));
      if (pic) { try { URL.revokeObjectURL(pic); } catch (e) {} }
      pic = u;
      if (model) { drawCard(model); drawMap(model.map); }
    }).catch(function () { picV = 0; });
  }

  // MARK: (2026-11-30) the roads and the song the page asks for itself
  var roads = {}, roadSeen = {}, roadAsked = {}, polled = null, musicTimer = null, musicUser = "", musicBusy = false;
  /// The state as drawn: the newest song (the payload's or the relay's), the roads found.
  function prep(s, rs, pm, mem) {
    var o = withRoads(s, rs || {});
    if (mem) o = keepRoad(o, mem);
    if (pm && o.music && typeof o.music === "object") {
      var f = freshest(o.music, pm);
      if (f !== o.music) {
        var c = {}, k;
        for (k in o) if (Object.prototype.hasOwnProperty.call(o, k)) c[k] = o[k];
        c.music = f;
        o = c;
      }
    }
    return o;
  }
  /// (2026-11-30) A state with no road for the ride it's on (over the payload's budget, the phone's copy gone) keeps
  /// the last one seen for that ride (mem: ride -> encoded road, for this page only).
  function keepRoad(s, mem) {
    var legs = Array.isArray(s.legs) ? s.legs : [];
    if (!legs.length) return s;
    var cur = Math.max(0, Math.min(legs.length - 1, Math.floor(num(s.leg) || 0)));
    while (cur < legs.length - 1 && !isRide(legs[cur])) cur++;
    var g = legs[cur] || {}, id = cur + "|" + str(g.mode) + "|" + str(g.line) + "|" + str(g.to);
    if (decode(s.shape).length > 1) { mem[id] = s.shape; return s; }
    if (decode(g.shape).length > 2) { mem[id] = g.shape; return s; }
    if (!mem[id]) return s;
    var o = {}, k;
    for (k in s) if (Object.prototype.hasOwnProperty.call(s, k)) o[k] = s[k];
    o.shape = mem[id];
    return o;
  }
  function askRoads(s) {
    roadAsks(s).forEach(function (x) {
      if (roadAsked[x.q]) return;
      roadAsked[x.q] = 1;
      fetch("/live/v1/road?" + x.q).then(function (r) { return r.ok ? r.json() : null; }).then(function (j) {
        if (!j || typeof j.shape !== "string" || decode(j.shape).length < 2) return;
        roads[x.q] = j.shape;
        if (last && !over) redraw(true);
      }).catch(function () { setTimeout(function () { delete roadAsked[x.q]; }, 60000); });
    });
  }
  function askMusic() {
    clearTimeout(musicTimer);
    var f = last ? feed(last) : null;
    if (!f || over || musicBusy || D.visibilityState === "hidden") return;
    musicBusy = true;
    if (f.user !== musicUser) { musicUser = f.user; polled = null; }
    fetch("/music/v1/now?user=" + encodeURIComponent(f.user) + "&app=" + f.app, { cache: "no-store" }).then(function (r) {
      return r.ok ? r.json() : null;
    }).then(function (j) {
      if (j && typeof j === "object" && typeof j.at === "string") { polled = { user: f.user, app: f.app, body: j }; if (last && !over) redraw(false); }
    }).catch(function () {}).then(function () { musicBusy = false; if (!over) musicTimer = setTimeout(askMusic, 10000); });
  }
  function redraw(map) {
    model = view(prep(last, roads, polled, roadSeen), lastAt, Date.now() / 1000, lastBeat);
    drawCard(model);
    if (map) drawMap(model.map);
  }

  // MARK: polling
  function render(s, relayAt, beatAt) {
    var firstFeed = !last || !feed(last);
    last = s; lastAt = relayAt; lastBeat = num(beatAt);
    askRoads(s);
    if (firstFeed && feed(s)) askMusic();
    model = view(prep(s, roads, polled, roadSeen), relayAt, Date.now() / 1000, lastBeat);
    drawCard(model);
    drawMap(model.map);
    loadPic(model.pic);
  }
  function next(ms) { clearTimeout(timer); if (!over && D.visibilityState !== "hidden") timer = setTimeout(poll, ms); }
  function poll() {
    fetch("/live/v1/get?t=" + encodeURIComponent(token), { cache: "no-store" }).then(function (r) {
      if (r.status === 404 || r.status === 410) { forget(); ended("This link has ended"); return null; }
      if (r.status === 429) { next(30000); return null; }
      if (!r.ok) throw new Error("status " + r.status);
      return r.json();
    }).then(function (j) {
      if (!j) return;
      return open(j.data, "hw-live-v1\n").then(function (s) {
        errors = 0;
        setItem("hw-live:" + token, keyText);
        if (keyKept) {
          // (the link as it should be, so it can be copied from here again)
          keyKept = false;
          try { history.replaceState(null, "", location.pathname + "#k=" + keyText); } catch (e) {}
        }
        seen = num(j.seen) || 0;
        takeReplies(j.replies);
        render(s && typeof s === "object" ? s : {}, j.at, j.hb);
        next(10000);
      }, function () { if (keyKept) forget(); ended("This link’s key doesn’t fit. Ask for the link again.", "Can’t open", "warn"); });
    }).catch(function () {
      errors += 1;
      if (errors >= 2) { var a = $("age"); a.hidden = false; $("ageText").textContent = "can’t reach the trip right now, trying again…"; $("ageDot").className = "dot grey"; }
      next(Math.min(60000, 15000 * errors));
    });
  }

  W.HWLive = { framePoints: framePoints, view: view, decode: decode, split: split, keyFrom: keyFrom, music: music, timeline: timeline, route: route,
    feed: feed, freshest: freshest, keepRoad: keepRoad, roadAsks: roadAsks, withRoads: withRoads, prep: prep, notices: notices, noticeLine: noticeLine,
    noticeWarns: noticeWarns, stopList: stopList, haltes: haltes, ink: ink };
  D.addEventListener("visibilitychange", function () { if (D.visibilityState === "visible" && key && !over) { poll(); askMusic(); } eqRun(); });
  var raw = keyText ? b64u(keyText) : null;
  if (!W.crypto || !crypto.subtle) { ended("This browser can’t open the trip. Try another browser.", "Can’t open", "warn"); return; }
  if (!/^[A-Za-z0-9_-]{22}$/.test(token) || !raw || raw.length !== 32) { missingKey(); return; }
  try {
    var ua = (W.navigator && navigator.userAgent) || "";
    if (/iPhone|iPad|iPod|Android/.test(ua)) { var oa = $("openApp"); oa.href = "haltewekker://live/" + token + "#k=" + keyText; oa.hidden = false; }
  } catch (e) {}
  setupMessages();
  mapInit();
  crypto.subtle.importKey("raw", raw, { name: "AES-GCM" }, false, ["encrypt", "decrypt"]).then(function (k) {
    key = k; poll();
    ticker = setInterval(function () { if (last && !over) redraw(false); }, 5000);
  }, function () { ended("This browser can’t open the trip. Try another browser.", "Can’t open", "warn"); });
})();
`;
