# PROBE ONLY (never merged): opens each Android screen with a set-up user (-e probeOpen), a screenshot per step.
import os, re, subprocess, sys, time, xml.etree.ElementTree as ET
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=60).stdout
def shot(name):
    p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    print("shot", p, flush=True)
def nodes():
    sh("shell", "uiautomator", "dump", "/sdcard/u.xml"); sh("pull", "/sdcard/u.xml", f"{OUT}/u.xml")
    try: root = ET.parse(f"{OUT}/u.xml").getroot()
    except Exception: return []
    out = []
    for e in root.iter("node"):
        t = (e.get("text") or "") + " " + (e.get("content-desc") or "")
        b = re.findall(r"\d+", e.get("bounds") or "")
        if len(b) == 4: out.append((t.strip(), [int(x) for x in b]))
    return out
def tap(words):
    for w in words:
        for t, b in nodes():
            if t and t.startswith(w):
                sh("shell", "input", "tap", str((b[0] + b[2]) // 2), str((b[1] + b[3]) // 2)); time.sleep(4); return t
    return None
def back(): sh("shell", "input", "keyevent", "4"); time.sleep(2)
def up(): sh("shell", "input", "swipe", "540", "1800", "540", "700", "400"); time.sleep(2)
def unstick():
    for _ in range(3):
        if not tap(["Wait", "Close app"]): break
def open_(screen):
    unstick(); sh("shell", "am", "force-stop", PKG)
    sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", screen); time.sleep(14); unstick()
log = open(f"{OUT}/{TAG}-texts.txt", "a")
def note(n): log.write(f"--- {n}: {[t for t, _ in nodes() if t][:70]}\n"); log.flush()
time.sleep(30)
for s in ["home", "plan", "settings", "friends", "wear", "week", "day"]:
    if TAG != "light" and s in ("week", "day"): continue
    open_(s); shot(s); note(s); up(); shot(s + "-b")
    if s == "home":
        for t in ["Search", "Where to"]:
            if tap([t]): shot("home-search"); note("home-search"); back(); break
    if s == "plan":
        if tap(["All stops around you"]): shot("plan-nearby"); note("plan-nearby")
        open_(s)
        if tap(["I'm on it"]): shot("plan-onit"); note("plan-onit"); back()
    if s == "settings":
        for t in (["Trips", "Your places", "School", "Friends", "Map", "Notifications", "Battery", "Help improve", "Advanced"] if TAG == "light" else ["Trips"]):
            if tap([t]): shot("settings-" + re.sub(r"\W+", "", t)); note("settings-" + t); up(); shot("settings-" + re.sub(r"\W+", "", t) + "-b"); back()
    if s == "friends":
        for t in ["I have a backup code", "Restore"]:
            if tap([t]): shot("friends-backup"); back(); break
