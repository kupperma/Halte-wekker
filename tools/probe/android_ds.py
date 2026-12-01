# PROBE ONLY (never merged): the DS gallery pages (-e probeOpen ds-<page>) and the main screens, one shot per step.
import os, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3]; DS = os.environ.get("PROBE_NO_DS") is None
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def shot(name):
    p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    print("shot", p, flush=True)
def up(): sh("shell", "input", "swipe", "540", "1800", "540", "700", "400"); time.sleep(2)
def open_(screen, wait=14):
    sh("shell", "am", "force-stop", PKG)
    sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", screen); time.sleep(wait)
time.sleep(20)
if DS:
    for p in ["buttons", "chips", "cards", "sheets", "states", "dock"]:
        open_("ds-" + p, 6); shot("ds-" + p)
        for i in range(1, 4): up(); shot(f"ds-{p}-{i}")
for s in ["home", "plan", "settings", "friends", "wear", "week"]:
    open_(s); shot("m-" + s); up(); shot("m-" + s + "-b")
