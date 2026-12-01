# PROBE ONLY (never merged): walks the Android app in an emulator by the texts on screen, with a screenshot per step.
import os, re, subprocess, sys, time, xml.etree.ElementTree as ET
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
n = [0]
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=60).stdout
def shot(name):
    n[0] += 1
    p = f"{OUT}/{TAG}-{n[0]:02d}-{name}.png"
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
        if len(b) == 4: out.append((t.strip(), e.get("clickable") == "true", [int(x) for x in b], e.get("class") or ""))
    return out
def texts(): return [t for t, _, _, _ in nodes() if t]
def tap_text(words, exact=False):
    for w in words:
        for t, c, b, k in nodes():
            if (t == w if exact else t.startswith(w)) and t:
                sh("shell", "input", "tap", str((b[0] + b[2]) // 2), str((b[1] + b[3]) // 2)); time.sleep(3); return t
    return None
def back(): sh("shell", "input", "keyevent", "4"); time.sleep(2)
def swipe_up(): sh("shell", "input", "swipe", "540", "1700", "540", "600", "400"); time.sleep(2)
def unstick():
    for _ in range(3):
        if not tap_text(["Wait", "Close app"], exact=True): break
def launch():
    unstick()
    sh("shell", "am", "force-stop", PKG); sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity"); time.sleep(12)
    unstick()

time.sleep(40); unstick(); launch(); shot("start")
with open(f"{OUT}/{TAG}-texts.txt", "a") as log:
    if TAG == "light":
        # the setup: allow, pick a school, use where I am, next...
        for i in range(22):
            ts = texts(); log.write(f"--- setup {i}: {ts[:40]}\n")
            if any(t.startswith("Which campus") for t in ts):
                for t2, c2, b2, k2 in nodes():
                    if "Breda" in t2 and not t2.startswith("Which"):
                        sh("shell", "input", "tap", str((b2[0] + b2[2]) // 2), str((b2[1] + b2[3]) // 2)); time.sleep(3); break
                shot("campus"); continue
            if any("School, university or city" in t for t in ts):
                tap_text(["School, university or city"]); sh("shell", "input", "text", "Breda"); time.sleep(4); shot("school-typed")
                if tap_text(["BUas", "Breda University"]): shot("school-picked"); continue
            unstick()
            if any(t.startswith("Location access for this app") or t == "Location permission" for t in ts):
                tap_text(["Allow all the time"], exact=True); back(); shot("after-system-settings"); continue
            hit = tap_text(["While using the app", "Only this time", "Use my location", "Keep this home", "Start", "Next", "Allow", "Continue", "Later", "Skip", "Done", "Got it", "Open the map", "Finish"], exact=True)
            if not hit: break
            shot("setup-" + re.sub(r"\W+", "", hit)[:20])
    for _ in range(3):
        ts = texts()
        if any(t.startswith("Location access for this app") or t == "Location permission" for t in ts): back()
    launch(); shot("home"); log.write(f"--- home: {texts()[:60]}\n")
    for t in ["Fastest trip", "Nearby", "Plan to school", "Plan home", "Friends", "Settings", "Search a place", "Start my trip"]:
        hit = tap_text([t])
        if not hit: log.write(f"--- no {t}\n"); continue
        time.sleep(5); shot(re.sub(r"\W+", "", t)); log.write(f"--- {t}: {texts()[:60]}\n")
        swipe_up(); shot(re.sub(r"\W+", "", t) + "-b")
        if t == "Settings" and TAG == "light":
            for s in ["Trips", "Your places", "School", "Notifications", "Battery", "Help improve", "Advanced"]:
                if tap_text([s]): shot("settings-" + re.sub(r"\W+", "", s)); swipe_up(); shot("settings-" + re.sub(r"\W+", "", s) + "-b"); back()
        back(); back()
        if PKG not in sh("shell", "dumpsys", "window").split("mCurrentFocus")[1][:200]: launch()
