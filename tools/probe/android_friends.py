# PROBE ONLY (never merged): the Friends tab, a friend's page, their chat and timetable, the Trips map, on the emulator.
import os, re, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def nodes():
    sh("shell", "rm", "-f", "/sdcard/ui.xml")
    print("dump:", sh("shell", "uiautomator", "dump", "/sdcard/ui.xml").strip()[:120], flush=True)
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
        for _ in range(4):
            ns = nodes()
            if any(pred(t, d) for t, d, _, _ in ns): break
            time.sleep(3)
        for t, d, x, y in ns:
            if pred(t, d):
                sh("shell", "input", "tap", str(x), str(y)); print("tap", what, t or d, flush=True); return True
        if i < swipes: sh("shell", "input", "swipe", "500", "1700", "500", "900"); time.sleep(2)
    print("PROBE no", what, flush=True); return False
time.sleep(10)
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "friends"); time.sleep(45)
shot("f0-trips")
if not tap(lambda t, d: t == "Friends" or d.startswith("Friends"), "friends tab"): sh("shell", "input", "tap", "540", "2232")
time.sleep(8)
shot("f1-friends")
sh("shell", "input", "swipe", "500", "1700", "500", "900"); time.sleep(2); shot("f1b-friends")
sh("shell", "input", "swipe", "500", "900", "500", "1700"); time.sleep(1); sh("shell", "input", "swipe", "500", "900", "500", "1700"); time.sleep(1)
if tap(lambda t, d: t.startswith("Test friend") or d.startswith("Test friend"), "the test friend", swipes=2):
    time.sleep(6); shot("f2-friend")
    sh("shell", "input", "swipe", "500", "1700", "500", "900"); time.sleep(2); shot("f2b-friend")
    sh("shell", "input", "swipe", "500", "900", "500", "1700"); time.sleep(1); sh("shell", "input", "swipe", "500", "900", "500", "1700"); time.sleep(1)
    if tap(lambda t, d: t == "Chat" or d.startswith("Chat, 1 of") or d.startswith("Message Test friend"), "chat"):
        time.sleep(5); shot("f3-chat")
    if not tap(lambda t, d: t == "Timetable" or d.startswith("Timetable,"), "timetable"):
        sh("shell", "input", "keyevent", "4"); time.sleep(3)
        tap(lambda t, d: t == "Compare" or d.startswith("Compare"), "compare", swipes=2)
    time.sleep(10); shot("f4-timetable")
    sh("shell", "input", "keyevent", "4"); time.sleep(3); shot("f5-back")
if not tap(lambda t, d: t == "Trips" or d == "Trips", "trips tab"): sh("shell", "input", "tap", "173", "2232")
time.sleep(8); shot("f6-trips-faces")
