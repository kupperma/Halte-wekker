# PROBE ONLY (never merged): the You tab, its pages, the home's Plan and Stops around you, on the emulator.
import os, re, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def nodes():
    sh("shell", "rm", "-f", "/sdcard/ui.xml")
    sh("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    x = sh("shell", "cat", "/sdcard/ui.xml")
    with open(f"{OUT}/{TAG}-last.xml", "w") as f: f.write(x)
    out = []
    for m in re.finditer(r'<node [^>]*?text="([^"]*)"[^>]*?content-desc="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x):
        t, d, a, b, c, e = m.groups()
        out.append((t, d, (int(a) + int(c)) // 2, (int(b) + int(e)) // 2))
    return out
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
        if i < swipes: sh("shell", "input", "swipe", "500", "1700", "500", "900"); time.sleep(2)
    print("PROBE no", what, flush=True); return False
def back(): sh("shell", "input", "keyevent", "4"); time.sleep(3)
def you():
    if not tap(lambda t, d: t == "You" or d == "You", "you tab"): sh("shell", "input", "tap", "907", "2232")
    time.sleep(3)
def top():
    you(); you()
time.sleep(10)
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "you"); time.sleep(35)
shot("y0-trips")
you(); shot("y1-you")
sh("shell", "input", "swipe", "500", "1700", "500", "700"); time.sleep(2); shot("y1b-you")
sh("shell", "input", "swipe", "500", "1700", "500", "700"); time.sleep(2); shot("y1c-you")
top()
if tap(lambda t, d: t.startswith("Leaderboard") or d.startswith("Leaderboard"), "leaderboard", swipes=2): time.sleep(4); shot("y4-leaderboard"); back()
top()
if tap(lambda t, d: t.startswith("Before you nap") or d.startswith("Before you nap"), "tips", swipes=2): time.sleep(3); shot("y5-tips"); back()
top()
if tap(lambda t, d: t == "School & mornings" or d.startswith("School & mornings"), "school", swipes=3):
    time.sleep(3); shot("y6-school")
    if tap(lambda t, d: "alendar" in t, "calendars", swipes=4):
        time.sleep(3); shot("y6b-calendars"); back(); shot("y6c-back-from-calendars")
top()
if tap(lambda t, d: t == "Trips & alarm" or d.startswith("Trips & alarm"), "trips topic", swipes=3): time.sleep(3); shot("y7-trips-topic"); back()
top()
if tap(lambda t, d: t == "Search settings", "search"):
    sh("shell", "input", "text", "leader"); time.sleep(2); shot("y8-search")
