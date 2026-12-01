# PROBE ONLY (never merged): Plan > take a trip > the dock > open it > back > x (Undo), on the emulator.
import os, re, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def shot(name):
    p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    print("shot", p, flush=True)
def nodes():
    sh("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    x = sh("shell", "cat", "/sdcard/ui.xml")
    with open(f"{OUT}/{TAG}-last.xml", "w") as f: f.write(x)
    out = []
    for m in re.finditer(r'<node [^>]*?text="([^"]*)"[^>]*?content-desc="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x):
        t, d, a, b, c, e = m.groups()
        out.append((t, d, (int(a) + int(c)) // 2, (int(b) + int(e)) // 2))
    return out
def tap(pred, what):
    ns = nodes()
    for t, d, x, y in ns:
        if t == "Wait" and any("isn't responding" in u for u, _, _, _ in ns):
            sh("shell", "input", "tap", str(x), str(y)); time.sleep(2); ns = nodes(); break
    for t, d, x, y in ns:
        if pred(t, d):
            sh("shell", "input", "tap", str(x), str(y)); print("tap", what, t or d, flush=True); return True
    print("PROBE no", what, flush=True); return False
time.sleep(15)
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "plan"); time.sleep(25)
shot("a1-plan")
tap(lambda t, d: t == "Your trip and other times", "your trip"); time.sleep(4)
shot("a2-plan-trips")
if tap(lambda t, d: t.startswith("Take the") or t == "Take this trip", "take"):
    time.sleep(6); shot("a3-docked")
    if tap(lambda t, d: d.startswith("Your trip:"), "dock"):
        time.sleep(5); shot("a4-open")
        sh("shell", "input", "swipe", "500", "1700", "500", "700"); time.sleep(2); shot("a4-open-b")
        sh("shell", "input", "keyevent", "4"); time.sleep(4); shot("a5-back")
    if tap(lambda t, d: d.startswith("Clear this trip"), "clear"):
        time.sleep(1); shot("a6-undo")
