// Magazine vote: the screen page (projector, 16:9, seen from the back of a room).
// Medium: web & app on a fixed 1920x1080 canvas -> grid followed strictly: 8/16/32 spacing, card radius 24.
// Golden ratio (1 : 1.618): results area and QR panel split 61.8fr : 38.2fr, so the QR code is as big as it can be.
// Hierarchy: title top-left and bold (position, weight, size), then Overall as the focal point (emphasis): it is the
// only column on accent-soft with the heavier title; the categories sit on plain surface. The leader's bar is full width.
// Colour reasons: accent green = the app's brand colour (consistency) and "quality" for bars and the live dot;
// secondary grey for "reconnecting" (neutral, not alarming, since nobody on the stage can act on it);
// the QR card is white with dark text in both themes because a code must be dark on a light, calm background (rule 6).
// Type is sized for distance on both axes and on the column's own width (--fs below): 32.6 px at 1920x1080 with three
// categories, smaller on smaller or scaled screens and with more columns, so a number or a vote count is never cut.
import { page } from "./base.js";

const CSS = String.raw`
body{overflow:hidden}
main.screen{max-width:none;height:100vh;margin:0;padding:clamp(16px,1.7vw,32px);display:grid;grid-template-columns:61.8fr 38.2fr;gap:clamp(16px,1.7vw,32px)}
.results{min-width:0;display:flex;flex-direction:column;gap:clamp(16px,1.7vw,32px)}
.results h1{font-size:clamp(28px,min(3.4vw,6.4vh),64px);line-height:1.1;font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.cols{flex:1;min-height:0;display:flex;gap:16px}
.col{flex:1 1 0;min-width:0;background:var(--surface);border-radius:24px;padding:16px;display:flex;flex-direction:column;gap:16px;overflow:hidden;container-type:inline-size}
/* Row and column-title size. 1.7vw is 32.6 px at 1920 wide; 3.2vh keeps five rows with names on a short screen
   (1280x600); (column width - the row's two 8 px gaps) / 5.4 em keeps "=5 #37 125" (4.9 em in a wide font) on one
   line in a narrow column (4:3 projector, a laptop at 125 %, or five categories). Never below 12 px or above 48 px. */
.col{--fs:max(12px,min(clamp(18px,min(1.7vw,3.2vh),48px),calc((100cqi - 16px) / 5.4)))}
.col.overall{background:var(--accent-soft)}
.ct{font-size:var(--fs);line-height:1.2;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.overall .ct{font-weight:800;color:var(--accent-soft-text)}
.r{min-width:0}
.r1{display:flex;flex-wrap:wrap;align-items:baseline;gap:0 8px;font-size:var(--fs);line-height:1.2;font-weight:700}
.rk{color:var(--secondary)}
.overall .rk{color:var(--accent-soft-text)}
/* Rank and count never shrink. If a row is still too wide at 12 px (five categories on a 4:3 screen), .r1 wraps the
   count under the number, right-aligned, instead of cutting anything; the number is only cut if even that fails. */
.rk,.vt{flex-shrink:0;white-space:nowrap}
.no{flex:1 1 auto;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.vt{margin-left:auto}
.nm{font-size:var(--fs);line-height:1.2;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-height:1.2em}
.nm:empty{display:none}
.bar{height:12px;border-radius:6px;background:var(--surface3);overflow:hidden;margin-top:4px}
.overall .bar{background:var(--surface)}
.bar i{display:block;height:100%;width:0;border-radius:6px;background:var(--accent);transition:width 380ms cubic-bezier(.2,.8,.2,1)}
.hide{font-size:var(--fs);line-height:1.2;color:var(--secondary)}
.overall .hide{color:var(--accent-soft-text)}
.side{min-width:0;background:#FFFFFF;color:#14171A;border-radius:24px;padding:clamp(16px,1.7vw,32px);display:flex;flex-direction:column;align-items:center;justify-content:center;gap:16px;text-align:center}
.side img{display:block;width:min(100%,calc(100vh - 380px));aspect-ratio:1;height:auto}
.addr{font-size:clamp(32px,1.7vw,48px);line-height:1.2;font-weight:600;overflow-wrap:anywhere}
.cta-line{font-size:clamp(40px,3.4vw,64px);line-height:1.1;font-weight:800;color:#0A5C40}
.pv{font-size:clamp(32px,1.7vw,48px);line-height:1.2;color:#5B636B}
.dot{position:fixed;top:12px;right:12px;width:16px;height:16px;border-radius:8px;background:var(--secondary)}
.dot.live{background:var(--accent)}
`;

const BODY = `<main class="screen">
<section class="results"><h1 id="title"></h1><div class="cols" id="cols"></div></section>
<aside class="side"><img src="/qr.svg" alt="QR code to the vote page"><p class="addr" id="addr"></p><p class="cta-line" id="cta"></p><p class="pv" id="pv"></p></aside>
</main>
<span class="dot" id="dot" role="status" aria-label="Reconnecting"></span>`;

const SCRIPT = String.raw`
var colsEl = document.getElementById("cols");
var colNodes = {};
document.getElementById("addr").textContent = location.origin.replace(/^https?:\/\//, "");

function ensureCol(key) {
  if (colNodes[key]) return colNodes[key];
  var c = el("section", "col" + (key === "overall" ? " overall" : ""));
  var n = { root: c, title: el("h2", "ct"), body: el("div", "cb"), rows: [] };
  n.body.style.display = "flex"; n.body.style.flexDirection = "column"; n.body.style.gap = "16px";
  c.appendChild(n.title); c.appendChild(n.body);
  colNodes[key] = n;
  return n;
}

function makeRow() {
  var r = el("div", "r");
  var l1 = el("div", "r1");
  var rk = el("span", "rk"), no = el("span", "no"), vt = el("span", "vt");
  l1.appendChild(rk); l1.appendChild(no); l1.appendChild(vt);
  var nm = el("div", "nm");
  var bar = el("div", "bar"), fill = document.createElement("i");
  bar.appendChild(fill);
  r.appendChild(l1); r.appendChild(nm); r.appendChild(bar);
  return { root: r, rk: rk, no: no, vt: vt, nm: nm, fill: fill };
}

function render(s) {
  document.getElementById("title").textContent = s.title;
  document.title = s.title;
  var open = s.open;
  document.getElementById("cta").textContent = open ? "Scan to vote" : "Voting is closed";
  document.getElementById("pv").textContent = peopleVoted(s.voters);
  var cols = s.results ? s.results.columns : s.categories.concat(["x"]).map(function (t, i) {
    return { key: i === 0 ? "overall" : "c" + (i - 1), title: i === 0 ? "Overall" : s.categories[i - 1], rows: null };
  }).slice(0, s.categories.length + 1);
  var seen = {};
  cols.forEach(function (col) {
    seen[col.key] = true;
    var n = ensureCol(col.key);
    n.title.textContent = col.title;
    colsEl.appendChild(n.root);   // keeps the order, moves nothing that is already in place
    if (!col.rows) {
      n.rows = [];
      n.body.textContent = "";
      n.body.appendChild(el("p", "hide", "Results hidden until the reveal"));
      return;
    }
    if (n.rows.length === 0) n.body.textContent = "";
    var lead = col.rows.length ? col.rows[0].votes : 0;
    while (n.rows.length < col.rows.length) { var nr = makeRow(); n.rows.push(nr); n.body.appendChild(nr.root); }
    while (n.rows.length > col.rows.length) { n.body.removeChild(n.rows.pop().root); }
    col.rows.forEach(function (row, i) {
      var r = n.rows[i];
      r.rk.textContent = (row.tie ? "=" : "") + row.rank;
      r.no.textContent = "#" + row.number;
      r.vt.textContent = row.votes;
      r.nm.textContent = row.name;
      r.fill.style.width = lead > 0 ? (row.votes / lead * 100) + "%" : "0%";
    });
  });
  Object.keys(colNodes).forEach(function (k) {
    if (!seen[k]) { colsEl.removeChild(colNodes[k].root); delete colNodes[k]; }
  });
}

var dot = document.getElementById("dot");
window.pollLive = live({
  onState: render,
  onStatus: function (st) {
    dot.className = "dot" + (st === "live" ? " live" : "");
    dot.setAttribute("aria-label", st === "live" ? "Connected" : "Reconnecting");
  }
});
`;

export const SCREEN_PAGE = page({ title: "Screen", body: BODY, script: SCRIPT, css: CSS });
