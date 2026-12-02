# PROBE ONLY (never merged): the home and its search, on the emulator.
import os, re, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def nodes(save=None):
    sh("shell", "rm", "-f", "/sdcard/ui.xml"); sh("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    x = sh("shell", "cat", "/sdcard/ui.xml")
    if save:
        with open(f"{OUT}/{TAG}-{save}.xml", "w") as f: f.write(x)
    out = []
    for m in re.finditer(r'<node [^>]*?text="([^"]*)"[^>]*?content-desc="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x):
        t, d, a, b, c, e = m.groups(); out.append((t, d, (int(a) + int(c)) // 2, (int(b) + int(e)) // 2))
    return out
def unanr():
    ns = nodes(); w = [(x, y) for t, d, x, y in ns if t in ("Wait", "Close app")]
    if w: sh("shell", "input", "tap", str(w[0][0]), str(w[0][1])); time.sleep(2)
def shot(name):
    unanr(); p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    nodes(save=name); print("shot", p, flush=True)
def tap(pred, what):
    for _ in range(3):
        for t, d, x, y in nodes():
            if pred(t, d): sh("shell", "input", "tap", str(x), str(y)); print("tap", what, t or d, flush=True); return True
        time.sleep(2)
    print("PROBE no", what, flush=True); return False
def up(): sh("shell", "input", "swipe", "540", "1800", "540", "900", "400"); time.sleep(2)
def open_(screen, wait=16):
    sh("shell", "am", "force-stop", PKG)
    sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", screen); time.sleep(wait)
time.sleep(3)
open_("home", 30); shot("home"); up(); shot("home-up")
open_("home", 20)
if tap(lambda t, d: t.startswith("Where to") or d.startswith("Where to") or d == "Search a place" or t.startswith("Search"), "search"):
    time.sleep(4); shot("search")
    if tap(lambda t, d: d == "To" or t == "Where to?" or t.startswith("A place"), "to field"):
        time.sleep(2); sh("shell", "input", "text", "Eindh"); time.sleep(6); shot("search-typed")
        sh("shell", "input", "keyevent", "66"); time.sleep(10); shot("search-picked")
