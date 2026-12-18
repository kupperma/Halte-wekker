// Magazine vote: the vote page (phone). One step at a time in one <main>.
// Medium: web & app -> the grid is followed strictly: 4/8 spacing, 16 px edge, 6-column number grid (5 under 360 px).
// Golden ratio: the step title (28 px) to the body (17 px) is 1 : 1.65; the sticky CTA is 56 px high, 1 : 1.618 of
// the 34 px title line. Colour: one accent (the app's green = brand consistency) marks the single focal point per
// screen: the selected number and the CTA. Everything else is neutral. Danger red is used only for error lines.
// CTA labels say what happens next ("Next: <category>", "Check my votes", "Send my votes"), never "Continue".
import { page } from "./base.js";

const CSS = String.raw`
.hd{display:flex;align-items:baseline;justify-content:space-between;gap:16px;min-height:22px}
.back{min-height:44px;padding:0;border:0;background:none;color:var(--accent-text);font:inherit;font-weight:600;cursor:pointer}
.grid{display:grid;grid-template-columns:repeat(6,1fr);gap:8px}
@media (max-width:359px){.grid{grid-template-columns:repeat(5,1fr)}}
.num{min-height:44px;padding:4px 0;border:0;border-radius:16px;background:var(--surface2);color:var(--text);font:inherit;font-weight:600;cursor:pointer;display:flex;flex-direction:column;align-items:center;justify-content:center;transition:transform .12s ease-out}
.num:active:not(:disabled){transform:scale(.97)}
.num[aria-pressed=true]{background:var(--accent);color:var(--on-accent)}
.num:disabled{cursor:default;color:var(--secondary)}
.num small{font-size:12px;line-height:14px;font-weight:600}
.pickline{min-height:22px;overflow-wrap:anywhere}
.wide{display:block;width:100%}
.btn[aria-pressed=true]{background:var(--accent);color:var(--on-accent)}
.err{color:var(--danger);font-weight:600}
.dock{position:sticky;bottom:0;margin:24px calc(var(--edge) * -1) 0;padding:12px var(--edge) calc(12px + env(safe-area-inset-bottom));background:var(--page)}
.sum{display:block;width:100%;text-align:left;min-height:44px;padding:8px 16px;border:0;border-radius:16px;background:var(--surface);color:var(--text);font:inherit;cursor:pointer}
.sum{overflow-wrap:anywhere}
.strong{font-weight:700}
.list>*+*{margin-top:8px}
.rowline{display:flex;justify-content:space-between;gap:16px;padding:12px 16px;border-radius:16px;background:var(--surface)}
.rowline span:last-child{overflow-wrap:anywhere;text-align:right}
`;

const SCRIPT = String.raw`
var main = document.querySelector("main");
var S = null;          // last state from the server
var voter = null;      // 22-char code
var saved = null;      // ballot picks stored on the server for this phone, or null
var own = null;        // null = not answered, 0 = didn't make one, n = number
var picks = [];        // per category: number or null
var view = "steps";    // steps | done. "Voting is closed" is not a view: it shows whenever S.open is false,
                       // and the view underneath (with its step and picks) comes back when voting reopens.
var step = 0;
var sending = false;
var note = "";         // error line for the current step
var shownKey = null;   // which screen is on show (closed, done or a step): a new one starts at the top
var closedTimer = null;
var CLOSED_POLL_MS = 20000; // while "Voting is closed" shows, ask again this often (no WebSocket on phones)

function newVoter() {
  var b = new Uint8Array(16);
  crypto.getRandomValues(b);
  var s = "";
  for (var i = 0; i < b.length; i++) s += String.fromCharCode(b[i]);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
function getVoter() {
  var v = store.get("poll.voter");
  if (!v || !/^[A-Za-z0-9_-]{22}$/.test(v)) { v = newVoter(); store.set("poll.voter", v); }
  return v;
}
function nameOf(n) { return (S.names && S.names[n - 1]) || ""; }
function valid(n) { return typeof n === "number" && n >= 1 && n <= S.magazines; }
function label(n) {
  if (!valid(n)) return "–";
  var nm = nameOf(n);
  return nm ? n + " " + nm : String(n);
}
function savedPicks() {
  var out = [];
  for (var i = 0; i < S.categories.length; i++) out.push(saved && valid(saved[i]) ? saved[i] : null);
  return out;
}
function stepCount() { return (S.askOwn ? 1 : 0) + S.categories.length + 1; }
function catOf(i) { return i - (S.askOwn ? 1 : 0); }

function begin() {
  var o = parseInt(store.get("poll.own"), 10);
  own = S.askOwn && o >= 0 && o <= S.magazines ? o : null;
  picks = savedPicks();
  step = 0;
  note = "";
}

function clear() { while (main.firstChild) main.removeChild(main.firstChild); }
function header(n, total) {
  var h = el("div", "hd");
  h.appendChild(el("h1", "t-headline", S.title));
  if (n) h.appendChild(el("span", "t-sub muted", n + " of " + total));
  return h;
}
function foot() { return el("p", "t-foot muted", "Anonymous: this phone keeps a random code, not your name."); }
function focusTitle(t) { t.setAttribute("tabindex", "-1"); try { t.focus({ preventScroll: true }); } catch (e) {} }

function picksList(values) {
  var list = el("div", "list");
  for (var c = 0; c < S.categories.length; c++) {
    var r = el("div", "rowline t-body");
    r.appendChild(el("span", "", S.categories[c]));
    r.appendChild(el("span", "strong", label(values[c])));
    list.appendChild(r);
  }
  return list;
}

function render() {
  if (!S) return;
  clear();
  if (step >= stepCount()) step = stepCount() - 1;
  var key = !S.open ? "closed" : view === "done" ? "done" : "step" + step;
  if (!S.open) renderClosed();
  else if (view === "done") renderDone();
  else renderStep();
  watchClosed(!S.open);
  // A new screen (Next, Back, a Check row, an error that moves the step, Done, closed or reopened) starts at the
  // top, so its title and step count are in view; a re-render within the same screen keeps the scroll position.
  if (key !== shownKey) { shownKey = key; try { window.scrollTo(0, 0); } catch (e) {} }
  if (note) { var shown = main.querySelector(".err"); if (shown && shown.scrollIntoView) shown.scrollIntoView({ block: "nearest" }); }
}

function renderClosed() {
  var box = el("div", "stack");
  box.appendChild(header());
  var t = el("h2", "t-large", "Voting is closed");
  box.appendChild(t);
  if (saved) box.appendChild(picksList(savedPicks())); // the picks being edited stay in picks for the reopen
  box.appendChild(foot());
  main.appendChild(box);
  focusTitle(t);
}

function renderDone() {
  var box = el("div", "stack");
  box.appendChild(header());
  var t = el("h2", "t-large", "Your votes are in");
  box.appendChild(t);
  box.appendChild(picksList(picks));
  box.appendChild(el("p", "t-sub muted", peopleVoted(S.voters)));
  if (S.open) {
    var b = el("button", "btn wide", "Change my votes");
    b.type = "button";
    b.onclick = function () { begin(); view = "steps"; render(); };
    box.appendChild(b);
  }
  box.appendChild(foot());
  main.appendChild(box);
  focusTitle(t);
}

function numberGrid(selected, blocked, onPick) {
  var g = el("div", "grid");
  for (var n = 1; n <= S.magazines; n++) {
    (function (n) {
      var b = el("button", "num");
      b.type = "button";
      b.appendChild(el("span", "", String(n)));
      b.setAttribute("aria-pressed", selected === n ? "true" : "false");
      if (n === blocked) { b.disabled = true; b.appendChild(el("small", "", "yours")); }
      b.onclick = function () { onPick(n); };
      g.appendChild(b);
    })(n);
  }
  return g;
}

function renderStep() {
  var total = stepCount();
  var box = el("div", "stack");
  box.appendChild(header(step + 1, total));
  if (step > 0) {
    var back = el("button", "back", "‹ Back");
    back.type = "button";
    back.onclick = function () { note = ""; step--; render(); };
    box.appendChild(back);
  }
  var isOwn = S.askOwn && step === 0;
  var isCheck = step === total - 1;
  var cat = catOf(step);
  var title, ready, cta, action;
  var content = el("div", "stack");

  if (isOwn) {
    title = "Which magazine is yours?";
    ready = own !== null;
    cta = "Next: " + S.categories[0];
    var none = el("button", "btn wide", "I didn't make one");
    none.type = "button";
    none.setAttribute("aria-pressed", own === 0 ? "true" : "false");
    none.onclick = function () { own = 0; note = ""; render(); };
    content.appendChild(none);
    content.appendChild(numberGrid(own, 0, function (n) {
      own = n;
      for (var i = 0; i < picks.length; i++) if (picks[i] === n) picks[i] = null;
      note = "";
      render();
    }));
    var line = el("p", "t-sub pickline", own === 0 ? "✓ I didn't make one" : own ? "✓ " + label(own).replace(" ", " · ") : "");
    content.appendChild(line);
    action = function () { step++; render(); };
  } else if (isCheck) {
    title = "Check your votes";
    ready = true;
    cta = "Send my votes";
    var list = el("div", "list");
    for (var c = 0; c < S.categories.length; c++) {
      (function (c) {
        var r = el("button", "sum t-body");
        r.type = "button";
        var lead = el("span", "", S.categories[c] + " · ");
        lead.appendChild(el("span", "strong", label(picks[c])));
        r.appendChild(lead);
        r.onclick = function () { note = ""; step = c + (S.askOwn ? 1 : 0); render(); };
        list.appendChild(r);
      })(c);
    }
    content.appendChild(list);
    action = send;
  } else {
    title = S.categories[cat];
    ready = valid(picks[cat]);
    cta = cat === S.categories.length - 1 ? "Check my votes" : "Next: " + S.categories[cat + 1];
    content.appendChild(numberGrid(picks[cat], own > 0 ? own : 0, function (n) { picks[cat] = n; note = ""; render(); }));
    content.appendChild(el("p", "t-sub pickline", valid(picks[cat]) ? "✓ " + picks[cat] + (nameOf(picks[cat]) ? " · " + nameOf(picks[cat]) : "") : ""));
    action = function () { step++; render(); };
  }

  var t = el("h2", "t-large", title);
  box.appendChild(t);
  // The error line sits right under the title, so it is in view when its step opens at the top (hierarchy: position).
  if (note) { var e = el("p", "err t-sub", note); e.setAttribute("role", "alert"); box.appendChild(e); }
  box.appendChild(content);
  box.appendChild(foot());
  var dock = el("div", "dock");
  var go = el("button", "cta", cta);
  go.type = "button";
  go.disabled = !ready || (isCheck && sending);
  go.onclick = function () { if (!go.disabled) action(); };
  dock.appendChild(go);
  box.appendChild(dock);
  main.appendChild(box);
  if (step > 0 || note) focusTitle(t);
}

function send() {
  if (sending) return;
  sending = true;
  render();
  var body = { voter: voter, own: S.askOwn && own > 0 ? own : null, picks: picks.slice() };
  api("/api/vote", { body: body }).then(function (r) {
    sending = false;
    saved = picks.slice();
    if (S.askOwn && own !== null) store.set("poll.own", own);
    S.voters = r && typeof r.voters === "number" ? r.voters : S.voters;
    note = "";
    view = "done";
    render();
  }, function (err) {
    sending = false;
    var code = err && err.error;
    if (code === "own_pick") {
      var at = picks.indexOf(own);
      if (at < 0) at = 0;
      picks[at] = null;
      step = at + (S.askOwn ? 1 : 0);
      note = "That is your own magazine. Pick another one.";
    } else if (code === "closed") {
      S.open = false; // shows "Voting is closed"; view, step and picks stay for when voting reopens
      note = "";
    } else {
      note = "Couldn't send. Try again.";
    }
    render();
  });
}

voter = getVoter();

// New state from the server. Within a step nothing is redrawn (the voter keeps their place); the Done and closed
// screens are redrawn, and so is every screen when voting opens or closes.
function onState(s) {
  var wasOpen = S ? S.open : null;
  S = s;
  if (S.open !== wasOpen) note = ""; // an old error line does not belong on the reopened step
  if (view === "done" || !S.open || S.open !== wasOpen) render();
}
function refresh() { return api("/api/state").then(onState, function () {}); }
function watchClosed(on) {
  if (on && !closedTimer) closedTimer = setInterval(function () { if (document.visibilityState !== "hidden") refresh(); }, CLOSED_POLL_MS);
  if (!on && closedTimer) { clearInterval(closedTimer); closedTimer = null; }
}
// Phones do not open a WebSocket (spec): the page asks for the state when it opens, after sending, when it comes
// back to the foreground, and every 20 s while it shows "Voting is closed".
document.addEventListener("visibilitychange", function () { if (S && document.visibilityState === "visible") refresh(); });

function start() {
  main.appendChild(el("p", "t-sub muted", "Loading…"));
  Promise.all([
    api("/api/state"),
    api("/api/ballot?voter=" + encodeURIComponent(voter)).then(function (b) { return b && b.picks; }, function () { return null; })
  ]).then(function (r) {
    S = r[0];
    saved = Array.isArray(r[1]) ? r[1] : null;
    begin();
    view = saved ? "done" : "steps";
    render();
  }, function () {
    clear();
    var box = el("div", "stack");
    box.appendChild(el("p", "err t-body", "Couldn't load. Try again."));
    var b = el("button", "cta", "Try again");
    b.type = "button";
    b.onclick = function () { clear(); start(); };
    box.appendChild(b);
    main.appendChild(box);
  });
}
start();
`;

export const VOTE_PAGE = page({ title: "Vote", body: "<main></main>", css: CSS, script: SCRIPT });
