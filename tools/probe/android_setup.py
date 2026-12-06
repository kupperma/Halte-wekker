# PROBE ONLY (never merged): the first-run setup, every way of choosing a school and a home, to Done, the home screen
# and Plan to School, on the emulator. Usage: android_setup.py <out> <pkg> <path>
import os, re, subprocess, sys, time, html
OUT = sys.argv[1]; PKG = sys.argv[2]; PATH = sys.argv[3]
os.makedirs(OUT, exist_ok=True)
n = [0]
def sh(*a, inp=None): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=120, input=inp).stdout
def shot(name):
    n[0] += 1
    p = f"{OUT}/{PATH}-{n[0]:02d}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    print("shot", p, flush=True)
def nodes(again=True):
    sh("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    x = sh("shell", "cat", "/sdcard/ui.xml")
    with open(f"{OUT}/{PATH}-last.xml", "w") as f: f.write(x)
    out = []
    for m in re.finditer(r'<node [^>]*?text="([^"]*)"[^>]*?content-desc="([^"]*)"[^>]*?enabled="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x):
        t, d, en, a, b, c, e = m.groups()
        out.append((html.unescape(t), html.unescape(d), en == "true", (int(a) + int(c)) // 2, (int(b) + int(e)) // 2))
    # (the emulator's own "isn't responding" dialog: Wait)
    if again and any("isn't responding" in o[0] for o in out):
        w = next((o for o in out if o[0] == "Wait"), None)
        if w: sh("shell", "input", "tap", str(w[3]), str(w[4])); print("dismissed an ANR dialog", flush=True); time.sleep(3); return nodes(False)
    return out
def texts(): return [t for t, d, en, x, y in nodes() if t]
def find(pred, scrolls=4):
    for i in range(scrolls + 1):
        for t, d, en, x, y in nodes():
            if pred(t, d): return (t, d, en, x, y)
        if i < scrolls: sh("shell", "input", "swipe", "540", "1700", "540", "900", "400"); time.sleep(1.5)
    return None
def tap(pred, what, scrolls=4, wait=2.5):
    f = find(pred, scrolls)
    if not f: print("PROBE FAIL no", what, flush=True); shot("fail-" + what.replace(" ", "_")); return False
    sh("shell", "input", "tap", str(f[3]), str(f[4])); print("tap", what, "->", f[0] or f[1], flush=True); time.sleep(wait); return True
def kb_away():
    if "mInputShown=true" in sh("shell", "dumpsys", "input_method"): sh("shell", "input", "keyevent", "4"); time.sleep(1.5)
def type_in(label, text):
    if not tap(lambda t, d: t == label, "field " + label, wait=1): return
    sh("shell", "input", "text", text.replace(" ", "%s")); time.sleep(1); kb_away()
def bottom():
    kb_away()
    for _ in range(3): sh("shell", "input", "swipe", "540", "1700", "540", "600", "300"); time.sleep(0.8)
    time.sleep(1)
def tap_last(pred, what, wait=3):
    bottom()
    ns = [x for x in nodes() if pred(x[0], x[1])]
    if not ns: print("PROBE FAIL no", what, flush=True); shot("fail-" + what.replace(" ", "_")); return False
    t, d, en, x, y = ns[-1]
    sh("shell", "input", "tap", str(x), str(y)); print("tap", what, "->", t, "enabled" if en else "DISABLED", flush=True); time.sleep(wait); return True
def tap_below(header, pred, what, wait=3):
    kb_away()
    for i in range(4):
        ns = nodes()
        hy = next((y for t, d, en, x, y in ns if header(t)), None)
        if hy is not None:
            for t, d, en, x, y in ns:
                if y > hy and pred(t, d):
                    sh("shell", "input", "tap", str(x), str(y)); print("tap", what, "->", t, flush=True); time.sleep(wait); return True
        sh("shell", "input", "swipe", "540", "1500", "540", "1000", "400"); time.sleep(1.5)
    print("PROBE FAIL no", what, flush=True); shot("fail-" + what.replace(" ", "_")); return False
def check(cond, what): print(("PROBE OK " if cond else "PROBE FAIL ") + what, flush=True)

def launch(extra=None):
    sh("shell", "am", "force-stop", PKG)
    a = ["shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity"]
    if extra: a += ["-e", "probeOpen", extra]
    sh(*a); time.sleep(12)

def seed(profile_json):
    # a profile saved by an older version (SharedPreferences "haltewekker", key profile.v1)
    v = html.escape(profile_json, quote=True)
    xml = f"<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n    <string name=\"profile.v1\">{v}</string>\n</map>\n"
    sh("shell", f"run-as {PKG} sh -c 'mkdir -p shared_prefs && cat > shared_prefs/haltewekker.xml'", inp=xml)
    print("seeded", sh("shell", f"run-as {PKG} cat shared_prefs/haltewekker.xml"), flush=True)

def pin(where, swipe=(540, 1100, 380, 980)):
    tap(lambda t, d: t.startswith("Can") and "Pick it on the map" in t, "pick it on the map " + where)
    time.sleep(6); shot(where + "-pin-open")
    check(find(lambda t, d: t == "Use this spot", 0) is not None, where + " pin map open")
    sh("shell", "input", "swipe", *map(str, swipe), "800"); time.sleep(3)
    shot(where + "-pin-moved")
    tap(lambda t, d: t == "Use this spot", "use this spot " + where, scrolls=0, wait=4)

def rest_to_done():
    # 3. stops near home, 4. timetable (later), 5. mornings, 6. alarms, 7. help improve, 8. all set
    time.sleep(6); shot("stops")
    for i in range(8):
        if find(lambda t, d: t == "All set", 0): break
        tap_last(lambda t, d: t in ("Next", "Skip", "Later"), "next %d" % i)
    time.sleep(2); bottom(); shot("all-set")
    ts = texts()
    print("SUMMARY", ts, flush=True)
    check(not any("needed" in t for t in ts), "no 'needed' message")
    check("Not set" not in ts, "nothing 'Not set'")
    d = find(lambda t, d: t == "Done")
    check(d is not None and d[2], "Done enabled")
    shot("all-set-done")
    tap_last(lambda t, d: t == "Done", "done", wait=8)
    shot("home")
    check(find(lambda t, d: t == "All set", 0) is None, "left the setup (home screen)")

def plan_school():
    launch("plan"); time.sleep(30)
    shot("plan-to-school")
    ts = texts()
    print("PLAN", ts[:40], flush=True)
    check(not any("No trips found" in t for t in ts), "plan: no 'No trips found'")
    check(not any(t == "Set your school" for t in ts), "plan: school is set")
    check(any(re.fullmatch(r"\d{1,2}:\d{2}", t) or re.search(r"\bLeave\b|\bmin\b", t) for t in ts), "plan: trips listed")
    print("SAVED", sh("shell", f"run-as {PKG} cat shared_prefs/haltewekker.xml")[:900], flush=True)

sh("shell", "pm", "clear", PKG); time.sleep(2)
for p in ["ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "POST_NOTIFICATIONS", "ACTIVITY_RECOGNITION", "READ_CALENDAR"]:
    sh("shell", "pm", "grant", PKG, "android.permission." + p)

if PATH == "list":
    # A school from the list (Sint Lucas Eindhoven, new in the list), home with "Use my location"
    launch(); shot("welcome"); tap(lambda t, d: t == "Start", "start")
    type_in("School, university or city", "Sint Lucas"); time.sleep(2); shot("school-search")
    tap(lambda t, d: t == "Eindhoven, Boxtel", "sint lucas in the list")
    shot("campus"); tap(lambda t, d: t == "Eindhoven", "campus eindhoven")
    shot("home-step"); tap(lambda t, d: t == "Use my location", "use my location", wait=1)
    for _ in range(6): sh("emu", "geo", "fix", "5.5440", "51.6168"); time.sleep(2)
    time.sleep(3)
    rest_to_done(); plan_school()
elif PATH == "mapplace":
    # A place found on the map under schools (not in the list), home with a pin on the map
    launch(); tap(lambda t, d: t == "Start", "start")
    type_in("School, university or city", "Klokgebouw Eindhoven"); time.sleep(8); shot("school-search")
    tap_below(lambda t: t.startswith("On the map"), lambda t, d: t.startswith("Klokgebouw"), "klokgebouw on the map")
    shot("home-step"); pin("home")
    rest_to_done(); plan_school()
elif PATH == "pins":
    # School and home both pinned on the map (the map opens near you: Veghel)
    launch(); tap(lambda t, d: t == "Start", "start")
    shot("school-step"); pin("school", (540, 1100, 510, 920))       # (the country's map: about Eindhoven)
    shot("home-step"); tap(lambda t, d: t == "Back", "back to school", scrolls=0)
    shot("school-step-again")
    check(find(lambda t, d: t == "Keep this school", 0) is not None, "'Keep this school' after a pin")
    tap(lambda t, d: t == "Keep this school", "keep pinned school", scrolls=0)
    pin("home", (540, 1100, 500, 1060))                              # (opens around the school: a short way off)
    rest_to_done(); plan_school()
elif PATH == "old":
    # The friend's phone: a school picked on the map by 0.21.4/0.21.5 (not in that list), home set, setup run again
    seed('{"version":1,"setupDone":false,"schoolId":null,"campus":null,"school":{"name":"Sint Lucas","lat":51.44694,"lon":5.45468,"stopIds":[]},'
         '"home":{"name":"Home","lat":51.6168,"lon":5.544,"stopIds":[]},"homeStops":[]}')
    launch(); tap(lambda t, d: t == "Start", "start")
    shot("school-step")
    check(find(lambda t, d: t == "Keep Sint Lucas", 0) is not None, "'Keep Sint Lucas' from the saved profile")
    tap(lambda t, d: t == "Keep Sint Lucas", "keep sint lucas", scrolls=0)
    shot("home-step"); tap(lambda t, d: t == "Keep this home", "keep this home", scrolls=0)
    rest_to_done(); plan_school()
elif PATH == "oldlist":
    # A school from the list saved by an older version (BUas Breda), kept
    seed('{"version":1,"setupDone":false,"schoolId":"buas","campus":"Breda","school":{"name":"BUas Breda","lat":51.5853,"lon":4.7931,"stopIds":[]},'
         '"home":{"name":"Home","lat":51.6168,"lon":5.544,"stopIds":[]},"homeStops":[]}')
    launch(); tap(lambda t, d: t == "Start", "start")
    shot("school-step")
    tap(lambda t, d: t == "Keep BUas Breda", "keep buas", scrolls=0)
    tap(lambda t, d: t == "Keep this home", "keep this home", scrolls=0)
    rest_to_done(); plan_school()
elif PATH == "noschool":
    # Plan to School with a school saved at 0,0: "Set your school" and its button opens the setup
    seed('{"version":1,"setupDone":true,"school":{"name":"Sint Lucas","lat":0.0,"lon":0.0},"home":{"name":"Home","lat":51.6168,"lon":5.544}}')
    launch("plan"); time.sleep(8); shot("plan-no-school")
    check(find(lambda t, d: t == "Set your school", 0) is not None, "plan says 'Set your school'")
    check(find(lambda t, d: "No trips found" in t, 0) is None, "no 'No trips found'")
    tap_last(lambda t, d: t == "Set your school", "set your school button", wait=5)
    shot("setup-opened")
    check(find(lambda t, d: t.startswith("Welcome") or t == "Your school", 0) is not None, "the setup opened")
