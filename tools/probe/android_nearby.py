# PROBE ONLY (never merged): Plan > stops around you > a stop > whole trip > back, on the emulator.
import os, re, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def unanr():
    for _ in range(2):
        ns = nodes()
        w = [(x, y) for t, d, x, y in ns if t == "Wait"]
        if w and any("isn't responding" in u for u, _, _, _ in ns):
            sh("shell", "input", "tap", str(w[0][0]), str(w[0][1])); time.sleep(2)
        else: return
def shot(name):
    unanr()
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
def tap(pred, what, swipes=0):
    for i in range(swipes + 1):
        ns = nodes()
        for t, d, x, y in ns:
            if t == "Wait" and any("isn't responding" in u for u, _, _, _ in ns):
                sh("shell", "input", "tap", str(x), str(y)); time.sleep(2); ns = nodes(); break
        for t, d, x, y in ns:
            if pred(t, d):
                sh("shell", "input", "tap", str(x), str(y)); print("tap", what, t or d, flush=True); return True
        if i < swipes: sh("shell", "input", "swipe", "500", "1700", "500", "900"); time.sleep(2)
    print("PROBE no", what, flush=True); return False
time.sleep(15)
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "home"); time.sleep(20)
shot("n0-home")
if tap(lambda t, d: t == "Stops around you" or d == "Stops around you", "home stops", swipes=3):
    time.sleep(20); shot("n0b-home-stops"); sh("shell", "input", "keyevent", "4"); time.sleep(3)
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "plan"); time.sleep(25)
shot("n1-plan")
tap(lambda t, d: t == "Your trip and other times", "your trip"); time.sleep(4)
if tap(lambda t, d: t.startswith("Take the") or t == "Take this trip", "take"):
    time.sleep(6)
    if tap(lambda t, d: d.startswith("Your trip:"), "dock"):
        time.sleep(5); shot("n2-open")
        if tap(lambda t, d: t == "All stops around you", "all stops", swipes=2):
            time.sleep(20); shot("n3-stops")
            sh("shell", "input", "swipe", "500", "1700", "500", "900"); time.sleep(2); shot("n3b-stops")
            if tap(lambda t, d: "min walk" in t or "min walk" in d, "a stop", swipes=2):
                time.sleep(10); shot("n4-stop")
                tap(lambda t, d: t == "Whole trip", "whole trip"); time.sleep(2); shot("n5-whole")
                sh("shell", "input", "swipe", "500", "1700", "500", "900"); time.sleep(2); shot("n5b-whole")
                sh("shell", "input", "keyevent", "4"); time.sleep(3); shot("n6-back1")
                sh("shell", "input", "keyevent", "4"); time.sleep(3); shot("n7-back2")
