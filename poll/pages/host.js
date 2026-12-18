// Magazine vote: the host page. Medium: web & app -> strict 4/8 grid, 16 px edge, one 720 px column of cards.
// Golden ratio: the Voting card splits 1 : 1.618 (live count : controls); title 28 -> body 17 is 1 : 1.65.
// Colours: neutral surfaces with the single green accent on "Save changes" (the one primary action, emphasis);
// red only on "Clear all votes" (destructive, red = stop). CTA labels say what happens (school rule 5).
import { page } from "./base.js";

const CSS = String.raw`
main{max-width:720px}
label{display:block;font-size:15px;line-height:20px;font-weight:600;margin-bottom:4px}
.field+.field{margin-top:16px}
.switch{display:flex;align-items:center;gap:12px;min-height:44px}
.switch input{width:24px;min-height:24px;height:24px;accent-color:var(--accent)}
.switch label{margin:0;font-weight:400}
.msg{min-height:20px}
.err{color:var(--danger)}
.tablewrap{overflow-x:auto}
table.res{width:100%;border-collapse:collapse;font-size:15px;line-height:20px}
table.res caption{text-align:left;font-weight:700;padding:8px 0}
table.res th{text-align:left;color:var(--secondary);font-weight:600;font-size:13px;line-height:18px;padding:4px 8px;border-bottom:1px solid var(--divider)}
table.res td{padding:4px 8px;border-bottom:1px solid var(--divider);overflow-wrap:anywhere}
table.res td.n{font-variant-numeric:tabular-nums}
.links p{overflow-wrap:anywhere}
.top{display:flex;justify-content:space-between;align-items:center;gap:16px}
.bigcount{font-size:28px;line-height:34px;font-weight:700}
.vstack>*+*{margin-top:8px}
`;

const BODY = String.raw`
<main class="stack">
  <form id="login" class="card stack hidden">
    <h1 class="t-large">Host</h1>
    <div><label for="pw">Password</label><input id="pw" type="password" autocomplete="current-password"></div>
    <p id="loginErr" class="t-sub err msg" role="alert"></p>
    <button class="cta" type="submit">Open the host page</button>
  </form>
  <div id="app" class="stack hidden">
    <div class="top"><h1 class="t-large">Host</h1><button id="signout" class="btn" type="button">Sign out</button></div>

    <section class="card stack" aria-labelledby="h-contest">
      <h2 id="h-contest" class="t-title">Contest</h2>
      <div class="field"><label for="title">Title</label><input id="title" maxlength="80"></div>
      <div class="field"><label for="cats">Categories (one per line)</label><textarea id="cats"></textarea></div>
      <div class="field"><label for="mags">Number of magazines</label><input id="mags" type="number" min="2" max="200" inputmode="numeric"></div>
      <div class="field"><label for="names">Magazine names (one per line)</label><textarea id="names" style="min-height:176px"></textarea>
        <p id="nameNote" class="t-foot muted"></p></div>
      <div class="switch"><input id="askOwn" type="checkbox"><label for="askOwn">Ask voters which magazine is theirs</label></div>
      <button id="save" class="cta" type="button">Save changes</button>
      <p id="saveMsg" class="t-sub msg" role="status"></p>
      <p id="warn" class="t-foot muted hidden"></p>
    </section>

    <section class="card stack" aria-labelledby="h-voting">
      <h2 id="h-voting" class="t-title">Voting</h2>
      <div class="split">
        <p id="count" class="bigcount"></p>
        <div class="vstack">
          <button id="toggleOpen" class="btn" type="button" style="width:100%"></button>
          <button id="toggleShow" class="btn" type="button" style="width:100%"></button>
        </div>
      </div>
    </section>

    <section class="card stack" aria-labelledby="h-results">
      <h2 id="h-results" class="t-title">Results</h2>
      <div id="tables" class="stack"></div>
      <button id="csv" class="btn" type="button">Download results (CSV)</button>
    </section>

    <section class="card stack links" aria-labelledby="h-links">
      <h2 id="h-links" class="t-title">Links</h2>
      <p class="t-sub"><span class="muted">Vote</span><br><a id="voteLink"></a></p>
      <p class="t-sub"><span class="muted">Screen</span><br><a id="screenLink"></a></p>
    </section>

    <section class="card stack" aria-labelledby="h-danger">
      <h2 id="h-danger" class="t-title">Danger</h2>
      <div><label for="confirm">Type CLEAR to delete every vote</label><input id="confirm" autocomplete="off"></div>
      <button id="clear" class="btn btn-danger" type="button" disabled>Clear all votes</button>
      <p id="dangerMsg" class="t-sub msg" role="status"></p>
    </section>
  </div>
</main>`;

const SCRIPT = String.raw`
var KEY = "poll.hostKey";
var $ = function (id) { return document.getElementById(id); };
var key = store.get(KEY);
var state = null, formReady = false, liveHandle = null;

function showLogin(msg) {
  if (liveHandle) { liveHandle.close(); liveHandle = null; }
  formReady = false; state = null;
  $("app").classList.add("hidden");
  $("login").classList.remove("hidden");
  $("loginErr").textContent = msg || "";
}
function failText(e) {
  if (e && e.status === 401) return "That password is wrong.";
  if (e && e.status === 503) return "HOST_KEY is not set in Cloudflare yet.";
  return "Could not reach the server. Try again.";
}
function host(path, body) {
  return api("/api/host/" + path, { key: key, body: body === undefined ? {} : body });
}

function lines(text) {
  var a = text.split("\n").map(function (s) { return s.replace(/\r$/, ""); });
  while (a.length && a[a.length - 1].trim() === "") a.pop();
  return a;
}
function fillForm(s) {
  $("title").value = s.title;
  $("cats").value = s.categories.join("\n");
  $("mags").value = s.magazines;
  var names = s.names.slice();
  while (names.length && names[names.length - 1] === "") names.pop();
  $("names").value = names.join("\n");
  $("askOwn").checked = !!s.askOwn;
  formReady = true;
  nameNote();
}
function nameNote() {
  var k = lines($("names").value).length, n = parseInt($("mags").value, 10) || 0;
  var t = k + (k === 1 ? " name" : " names") + " for " + n + " magazines";
  if (k > n) t += "; the last " + (k - n) + (k - n === 1 ? " is" : " are") + " ignored";
  $("nameNote").textContent = t;
}
$("names").addEventListener("input", nameNote);
$("mags").addEventListener("input", nameNote);

function renderResults(cols) {
  var box = $("tables");
  box.textContent = "";
  cols.forEach(function (col) {
    var wrap = el("div", "tablewrap");
    var t = el("table", "res");
    t.appendChild(el("caption", "", col.title));
    var hr = el("tr");
    ["Rank", "No.", "Name", "Votes"].forEach(function (h) { var th = el("th", "", h); th.scope = "col"; hr.appendChild(th); });
    var head = el("thead"); head.appendChild(hr); t.appendChild(head);
    var body = el("tbody");
    col.rows.forEach(function (r) {
      var tr = el("tr");
      tr.appendChild(el("td", "n", (r.tie ? "=" : "") + r.rank));
      tr.appendChild(el("td", "n", "#" + r.number));
      tr.appendChild(el("td", "", r.name));
      tr.appendChild(el("td", "n", String(r.votes)));
      body.appendChild(tr);
    });
    t.appendChild(body); wrap.appendChild(t); box.appendChild(wrap);
  });
}

function render(s) {
  state = s;
  $("login").classList.add("hidden");
  $("app").classList.remove("hidden");
  if (!formReady) fillForm(s);
  $("count").textContent = peopleVoted(s.voters);
  $("toggleOpen").textContent = s.open ? "Close voting" : "Open voting";
  $("toggleShow").textContent = s.showResults ? "Hide results on screens" : "Show results on screens";
  var w = $("warn");
  if (s.voters > 0) {
    w.textContent = s.voters + (s.voters === 1 ? " vote is in" : " votes are in") + "; changing the categories or the number of magazines can change the count. Clear all votes first if this is a fresh start.";
    w.classList.remove("hidden");
  } else w.classList.add("hidden");
  if (s.results) renderResults(s.results.columns);
}

function start() {
  $("voteLink").textContent = location.origin + "/";
  $("voteLink").href = "/";
  $("screenLink").textContent = location.origin + "/screen";
  $("screenLink").href = "/screen";
  if (liveHandle) liveHandle.close();
  liveHandle = live({ hostKey: key, onState: render });
}

function lost(e) {
  if (e && e.status === 401) { store.remove(KEY); key = null; showLogin("That password is wrong."); return true; }
  return false;
}

$("login").addEventListener("submit", function (ev) {
  ev.preventDefault();
  var k = $("pw").value;
  $("loginErr").textContent = "";
  api("/api/host/state", { key: k }).then(function (s) {
    key = k; store.set(KEY, k); $("pw").value = "";
    start(); render(s);
  }, function (e) { $("loginErr").textContent = failText(e); });
});

$("signout").addEventListener("click", function () { store.remove(KEY); key = null; showLogin(""); });

$("save").addEventListener("click", function () {
  var msg = $("saveMsg");
  msg.className = "t-sub msg muted"; msg.textContent = "Saving…";
  host("settings", {
    title: $("title").value,
    categories: lines($("cats").value),
    magazines: parseInt($("mags").value, 10),
    names: lines($("names").value),
    askOwn: $("askOwn").checked
  }).then(function (r) {
    fillForm(r.state); render(r.state);
    msg.className = "t-sub msg"; msg.textContent = "Saved";
  }, function (e) {
    if (lost(e)) return;
    msg.className = "t-sub msg err";
    msg.textContent = e && e.error === "bad_settings" ? "Check the " + (e.field || "settings") + " field." : "Could not save. Try again.";
  });
});

function flip(path, body) {
  host(path, body).then(function (r) { render(r.state); }, lost);
}
$("toggleOpen").addEventListener("click", function () { if (state) flip("voting", { open: !state.open }); });
$("toggleShow").addEventListener("click", function () { if (state) flip("results", { show: !state.showResults }); });

$("csv").addEventListener("click", function () {
  fetch("/api/host/export.csv", { headers: { Authorization: "Bearer " + key } }).then(function (res) {
    if (!res.ok) throw { status: res.status };
    return res.blob();
  }).then(function (blob) {
    var a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = "magazine-vote-results.csv";
    document.body.appendChild(a); a.click(); a.remove();
    setTimeout(function () { URL.revokeObjectURL(a.href); }, 1000);
  }).catch(function (e) { if (!lost(e)) alert2("Could not download. Try again."); });
});
function alert2(t) { $("dangerMsg").textContent = t; }

$("confirm").addEventListener("input", function () { $("clear").disabled = $("confirm").value !== "CLEAR"; });
$("clear").addEventListener("click", function () {
  host("clear", { confirm: $("confirm").value }).then(function (r) {
    $("confirm").value = ""; $("clear").disabled = true;
    $("dangerMsg").textContent = "All votes deleted.";
    render(r.state);
  }, function (e) { if (!lost(e)) $("dangerMsg").textContent = "Could not clear. Try again."; });
});

if (key) {
  api("/api/host/state", { key: key }).then(function (s) { start(); render(s); }, function (e) {
    if (e && (e.status === 401 || e.status === 503)) { store.remove(KEY); key = null; showLogin(failText(e)); }
    else showLogin(failText(e));
  });
} else showLogin("");
`;

export const HOST_PAGE = page({ title: "Host", body: BODY, script: SCRIPT, css: CSS });
