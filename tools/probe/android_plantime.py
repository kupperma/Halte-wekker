# PROBE ONLY (never merged): Plan > By train > a train > the dock, on the emulator.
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
    for t, d, x, y in nodes():
        if pred(t, d):
            sh("shell", "input", "tap", str(x), str(y)); print("tap", what, t or d, flush=True); return True
    print("PROBE no", what, flush=True); return False
time.sleep(20)
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "plan"); time.sleep(20)
shot("p1-plan")
if tap(lambda t, d: t.startswith("By train · tomorrow"), "by train"):
    time.sleep(18); shot("p2-trains")
    sh("shell", "input", "swipe", "500", "1600", "500", "900"); time.sleep(2); shot("p2-trains-b")
    if tap(lambda t, d: re.match(r"^\d\d:\d\d → \d\d:\d\d$", t) is not None or d.startswith("IC "), "a train"):
        time.sleep(8); shot("p3-docked")
        sh("shell", "am", "force-stop", PKG)
        sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity"); time.sleep(15); shot("p4-docked-restart")
