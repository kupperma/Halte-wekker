// Magazine vote: shared page shell, CSS (tokens from design/tokens.json) and browser helpers.
// Medium: web & app, so the grid is followed strictly: 4/8 spacing, 16 px edge, one 480 px column on phones.
// Golden ratio (1 : 1.618): .split divides a row 1 : 1.618; the type steps 17 -> 28 px are 1 : 1.65.
// Colour reasons: green accent = the app's own brand colour (consistency) and signals "go / quality";
// danger red only for destructive actions (red = strength, stop); everything else neutral so the one
// accent is the single focal point (emphasis). Both modes keep WCAG 4.5:1 text (tokens.json contrast pairs).

export const CSS = String.raw`
:root{--page:#F1F3F5;--surface:#FFFFFF;--surface2:#F6F7F9;--surface3:#E9ECEF;--divider:#E3E6E9;--text:#14171A;--secondary:#5B636B;--accent:#0E7A55;--accent-text:#0E7A55;--accent-soft:#E3F3EC;--accent-soft-text:#0A5C40;--danger:#B3261E;--danger-soft:#FBE4E2;--on-accent:#FFFFFF;--edge:16px}
@media (prefers-color-scheme:dark){:root{--page:#111417;--surface:#1C1F23;--surface2:#24282D;--surface3:#2C3137;--divider:#33383E;--text:#ECEEF0;--secondary:#A3ABB3;--accent:#0E7A55;--accent-text:#4CC792;--accent-soft:#163A2C;--accent-soft-text:#8FE0BB;--danger:#FF6B5C;--danger-soft:#3A1C1A;--on-accent:#FFFFFF}}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{margin:0;background:var(--page);color:var(--text);font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",Roboto,"Segoe UI",sans-serif;font-size:17px;line-height:22px}
main{max-width:480px;margin:0 auto;padding:16px var(--edge) 32px}
h1,h2,h3,p{margin:0}
.t-large{font-size:28px;line-height:34px;font-weight:700}
.t-title{font-size:22px;line-height:28px;font-weight:700}
.t-headline{font-size:17px;line-height:22px;font-weight:700}
.t-body{font-size:17px;line-height:22px}
.t-sub{font-size:15px;line-height:20px}
.t-foot{font-size:13px;line-height:18px}
.muted{color:var(--secondary)}
.stack>*+*{margin-top:16px}
.stack-s>*+*{margin-top:8px}
.row{display:flex;align-items:center;gap:8px}
.split{display:grid;grid-template-columns:1fr 1.618fr;gap:16px}
.card{background:var(--surface);border-radius:24px;padding:16px}
.cta{display:block;width:100%;height:56px;border:0;border-radius:16px;background:var(--accent);color:var(--on-accent);font:inherit;font-weight:700;cursor:pointer;transition:transform .12s ease-out}
.cta:active{transform:scale(.97)}
.cta:disabled{opacity:.5;cursor:default}
.btn{min-height:44px;padding:0 16px;border:0;border-radius:16px;background:var(--surface3);color:var(--text);font:inherit;font-weight:600;cursor:pointer}
.btn-danger{background:var(--danger-soft);color:var(--danger)}
.btn:disabled{opacity:.5;cursor:default}
input,select,textarea{font:inherit;color:var(--text);background:var(--surface2);border:1px solid var(--divider);border-radius:16px;min-height:44px;padding:8px 12px;width:100%}
textarea{min-height:88px}
a{color:var(--accent-text)}
:focus-visible{outline:2px solid var(--accent-text);outline-offset:2px}
.pill{display:inline-block;border-radius:6px;padding:0 8px;background:var(--accent-soft);color:var(--accent-soft-text);font-size:12px;line-height:16px;font-weight:700}
.hidden{display:none!important}
@media (prefers-reduced-motion:reduce){*{transition:none!important;animation:none!important}}
`;

// Browser-side helpers. Every server or host value is put on the page with textContent, never innerHTML.
export const CLIENT = String.raw`
function api(path, opts) {
  opts = opts || {};
  var ctl = new AbortController();
  var timer = setTimeout(function () { ctl.abort(); }, 10000);
  var headers = {};
  if (opts.body !== undefined) headers["Content-Type"] = "application/json";
  if (opts.key) headers["Authorization"] = "Bearer " + opts.key;
  return fetch(path, {
    method: opts.method || (opts.body !== undefined ? "POST" : "GET"),
    headers: headers,
    body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
    signal: ctl.signal
  }).then(function (res) {
    return res.text().then(function (text) {
      var data = null;
      try { data = text ? JSON.parse(text) : null; } catch (e) { data = null; }
      if (!res.ok) throw { status: res.status, error: (data && data.error) || "http_" + res.status };
      return data;
    });
  }, function () {
    throw { status: 0, error: "network" };
  }).then(function (v) { clearTimeout(timer); return v; }, function (e) { clearTimeout(timer); throw e; });
}

var store = (function () {
  var mem = {};
  function ls() { try { return window.localStorage; } catch (e) { return null; } }
  return {
    get: function (k) {
      try { var s = ls(); if (s) { var v = s.getItem(k); return v === null ? (k in mem ? mem[k] : null) : v; } } catch (e) {}
      return k in mem ? mem[k] : null;
    },
    set: function (k, v) {
      mem[k] = String(v);
      try { var s = ls(); if (s) s.setItem(k, String(v)); } catch (e) {}
    },
    remove: function (k) {
      delete mem[k];
      try { var s = ls(); if (s) s.removeItem(k); } catch (e) {}
    }
  };
})();

function el(tag, className, text) {
  var n = document.createElement(tag);
  if (className) n.className = className;
  if (text !== undefined && text !== null) n.textContent = text;
  return n;
}

function peopleVoted(n) { return n === 1 ? "1 person voted" : n + " people voted"; }

function live(o) {
  var ws = null, delay = 1000, poll = null, closed = false, pingT = null, deadT = null;
  var stateUrl = o.hostKey ? "/api/host/state" : "/api/state";
  function status(s) { if (o.onStatus) o.onStatus(s); }
  function fetchState() {
    api(stateUrl, { key: o.hostKey }).then(function (s) { o.onState(s); }, function () {});
  }
  function startPoll() { if (!poll) poll = setInterval(fetchState, 10000); }
  function stopPoll() { if (poll) { clearInterval(poll); poll = null; } }
  function quiet() { clearTimeout(pingT); clearTimeout(deadT); pingT = deadT = null; }
  // Heartbeat. Any message (a state, or "pong") shows the socket is alive. After 30 s of quiet send "ping"; after
  // 45 s with nothing back the connection is half-open (Wi-Fi roam, laptop sleep, a firewall dropping idle
  // connections) and no close event will come, so drop it and reconnect.
  function alive(sock) {
    quiet();
    pingT = setTimeout(function () { try { sock.send("ping"); } catch (e) {} }, 30000);
    deadT = setTimeout(function () {
      if (ws !== sock) return;
      ws = null;
      sock.onopen = sock.onmessage = sock.onclose = sock.onerror = null;
      try { sock.close(); } catch (e) {}
      retry();
    }, 45000);
  }
  function connect() {
    if (closed) return;
    var url = (location.protocol === "https:" ? "wss://" : "ws://") + location.host + "/api/live";
    try { ws = new WebSocket(url); } catch (e) { retry(); return; }
    var mine = ws;
    mine.onopen = function () {
      delay = 1000;
      alive(mine);
      if (o.hostKey) mine.send(JSON.stringify({ type: "host", key: o.hostKey }));
      stopPoll();
      fetchState();
      status("live");
    };
    mine.onmessage = function (ev) {
      if (ws === mine) alive(mine);
      var m; try { m = JSON.parse(ev.data); } catch (e) { return; }
      if (m && m.type === "state") o.onState(m);
    };
    mine.onclose = function () { if (ws === mine) { ws = null; quiet(); retry(); } };
    mine.onerror = function () { try { mine.close(); } catch (e) {} };
  }
  function retry() {
    if (closed) return;
    status("offline");
    startPoll();
    var d = delay;
    delay = Math.min(delay * 2, 30000);
    setTimeout(connect, d);
  }
  status("offline");
  fetchState();
  connect();
  return {
    close: function () { closed = true; quiet(); stopPoll(); if (ws) ws.close(); },
    socket: function () { return ws; }
  };
}
`;

export function page({ title, body, script, css = "" }) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#F1F3F5" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#111417" media="(prefers-color-scheme: dark)">
<title>${title}</title>
<style>${CSS}${css}</style>
</head>
<body>
${body}
<script>${CLIENT}
${script}</script>
</body>
</html>
`;
}
