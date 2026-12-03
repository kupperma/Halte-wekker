# PROBE ONLY (never merged): every screen for the Android look comparison, on the emulator.
import os, re, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
SHORT = len(sys.argv) > 4 and sys.argv[4] == "short"
os.makedirs(OUT, exist_ok=True)
PERMS = ["ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "POST_NOTIFICATIONS", "ACTIVITY_RECOGNITION", "READ_CALENDAR"]
def sh(*a):
    try: return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
    except subprocess.TimeoutExpired: print("PROBE timeout", a[:3], flush=True); return ""
def nodes(save=None):
    sh("shell", "rm", "-f", "/sdcard/ui.xml")
    sh("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    x = sh("shell", "cat", "/sdcard/ui.xml")
    if save:
        with open(f"{OUT}/{TAG}-{save}.xml", "w") as f: f.write(x)
    out = []
    for m in re.finditer(r'<node [^>]*?text="([^"]*)"[^>]*?content-desc="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x):
        t, d, a, b, c, e = m.groups()
        out.append((t, d, (int(a) + int(c)) // 2, (int(b) + int(e)) // 2))
    return out
def unanr():
    for _ in range(2):
        ns = nodes()
        w = [(x, y) for t, d, x, y in ns if t == "Wait"]
        if w and any("isn't responding" in u or "keeps stopping" in u for u, _, _, _ in ns):
            sh("shell", "input", "tap", str(w[0][0]), str(w[0][1])); time.sleep(2)
        else: return
def shot(name):
    unanr()
    p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    nodes(save=name)
    print("shot", p, flush=True)
def tap(pred, what, swipes=0):
    for i in range(swipes + 1):
        ns = []
        for _ in range(3):
            ns = nodes()
            if any(pred(t, d) for t, d, _, _ in ns): break
            time.sleep(2)
        for t, d, x, y in ns:
            if pred(t, d):
                sh("shell", "input", "tap", str(x), str(y)); print("tap", what, t or d, flush=True); return True
        if i < swipes: up()
    print("PROBE no", what, flush=True); return False
def up(): sh("shell", "input", "swipe", "540", "1800", "540", "800", "400"); time.sleep(2)
def back(): sh("shell", "input", "keyevent", "4"); time.sleep(3)
def grant():
    for p in PERMS: sh("shell", "pm", "grant", PKG, "android.permission." + p)
def open_(screen, wait=16):
    sh("shell", "am", "force-stop", PKG)
    sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", screen); time.sleep(wait)
def stage(f):
    try: f()
    except Exception as e: print("PROBE stage failed", e, flush=True)
time.sleep(5)
if not SHORT:
    sh("shell", "pm", "clear", PKG); grant()
    open_("setup", 12); shot("setup-1")
    for i in range(2, 7):
        if not tap(lambda t, d: t in ("Next", "Continue", "Get started", "Start", "Skip", "Not now", "Allow", "Done", "Use this", "Later") or d in ("Next", "Continue"), "setup next"): break
        time.sleep(4); shot(f"setup-{i}")
open_("home", 30); shot("home")
up(); shot("home-up")
if tap(lambda t, d: t.startswith("Where to") or d.startswith("Where to") or t.startswith("Search anywhere"), "search"): time.sleep(4); shot("search")
open_("dock", 20); shot("dock")
if tap(lambda t, d: "Leave" in t or "Leave" in d or "306" in d, "open dock"): time.sleep(5); shot("dock-open"); up(); shot("dock-open-up")
open_("plan", 18); shot("plan"); up(); shot("plan-up")
open_("stops", 22); shot("stops")
if tap(lambda t, d: (" m" in t and "walk" in t) or ("min walk" in d), "a stop"): time.sleep(6); shot("stop"); up(); shot("stop-up")
open_("ride", 16); shot("ride"); up(); shot("ride-up"); sh("shell", "am", "force-stop", PKG)
open_("change", 18); shot("change"); up(); shot("change-up"); sh("shell", "am", "force-stop", PKG)
sh("shell", "pm", "clear", PKG); grant()
open_("you", 18); shot("you"); up(); shot("you-up"); up(); shot("you-up2")
pages = ["wear", "day", "week", "year", "leaderboard", "tips", "topic:trips", "topic:places", "topic:school", "topic:friends",
         "topic:map", "topic:notifications", "topic:battery", "topic:share", "topic:advanced"]
if SHORT: pages = ["wear", "topic:trips", "topic:map"]
for p in pages:
    n = p.replace("topic:", "t-")
    open_("you:" + p, 14); shot("you-" + n); up(); shot("you-" + n + "-up")
open_("friends", 45); shot("friends"); up(); shot("friends-up")
sh("shell", "input", "swipe", "540", "800", "540", "1800", "300"); time.sleep(1); sh("shell", "input", "swipe", "540", "800", "540", "1800", "300"); time.sleep(1)
if tap(lambda t, d: t.startswith("Test friend") or d.startswith("Test friend"), "the test friend", swipes=2):
    time.sleep(6); shot("friend"); up(); shot("friend-up")
    for tb in ["Chat", "Trips", "Timetable"]:
        sh("shell", "input", "swipe", "540", "800", "540", "1800", "300"); time.sleep(1)
        if tap(lambda t, d: t == tb or t.startswith(tb + " ·") or d.startswith(tb + ","), tb): time.sleep(6); shot("friend-" + tb.lower())
    back(); back()
    if tap(lambda t, d: t.startswith("Meet") or d.startswith("Meet"), "meet", swipes=2): time.sleep(5); shot("meet")
sh("shell", "pm", "clear", PKG); grant()
