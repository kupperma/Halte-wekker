# PROBE ONLY (never merged): the chosen trip page (the dock opened all the way), before and after T2, on the emulator.
import os, re, subprocess, sys, time, html
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def dump():
    sh("shell", "uiautomator", "dump", "/sdcard/ui.xml"); return sh("shell", "cat", "/sdcard/ui.xml")
def shot(name):
    p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    with open(f"{OUT}/{TAG}-{name}.xml", "w") as f: f.write(dump())
    print("shot", p, flush=True)
def nodes():
    out = []
    for m in re.finditer(r'<node [^>]*?text="([^"]*)"[^>]*?content-desc="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', dump()):
        t, d, a, b, c, e = m.groups()
        out.append((html.unescape(t), html.unescape(d), (int(a) + int(c)) // 2, (int(b) + int(e)) // 2))
    return out
def tap(pred, what):
    for t, d, x, y in nodes():
        if pred(t, d): sh("shell", "input", "tap", str(x), str(y)); print("tap", what, t or d, flush=True); time.sleep(2.5); return True
    print("PROBE not found", what, flush=True); return False
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "dock"); time.sleep(30)
shot("1-dock")
sh("shell", "input", "swipe", "540", "1900", "540", "900", "400"); time.sleep(5); shot("2-open-half")
sh("shell", "input", "swipe", "540", "1500", "540", "300", "400"); time.sleep(8); shot("3-open-full")
sh("shell", "input", "swipe", "540", "1700", "540", "700", "400"); time.sleep(2); shot("4-open-scrolled")
sh("shell", "input", "swipe", "540", "700", "540", "1700", "400"); time.sleep(2)
if tap(lambda t, d: re.fullmatch(r"\d+ steps?", t) is not None, "steps"):
    time.sleep(2); shot("5-steps-open")
    sh("shell", "input", "swipe", "540", "1700", "540", "800", "400"); time.sleep(2); shot("6-steps-scrolled")
    tap(lambda t, d: t.startswith("Buses from") or t.startswith("Trains from"), "board"); time.sleep(6); shot("7-board")
    sh("shell", "input", "swipe", "540", "800", "540", "1900", "400"); time.sleep(2)
xs = [(t, d, x, y) for t, d, x, y in nodes() if d.startswith("Leave ") and ", there " in d]
if len(xs) > 1:
    t, d, x, y = xs[-1]; sh("shell", "input", "tap", str(x), str(y)); time.sleep(0.12); shot("8-swap-mid"); time.sleep(2); shot("9-swapped")
