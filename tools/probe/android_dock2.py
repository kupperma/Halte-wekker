# PROBE ONLY (never merged): the three tabs with a made-up trip docked or riding (-e probeOpen), a screenshot each.
import os, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=60).stdout
def shot(name):
    p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    print("shot", p, flush=True)
def open_(screen):
    sh("shell", "am", "force-stop", PKG)
    sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", screen); time.sleep(16)
time.sleep(25)
for s in ["home", "dock", "dockFriends", "dockYou", "dockWear", "dockPlan", "ride", "rideTrips", "rideYou"]:
    open_(s); shot(s)
    if s == "dockPlan":
        sh("shell", "input", "keyevent", "4"); time.sleep(3); shot("dockPlan-back")
    if s == "dockWear":
        sh("shell", "input", "keyevent", "4"); time.sleep(3); shot("dockWear-back")
        sh("shell", "input", "keyevent", "4"); time.sleep(3); shot("dockWear-back2")
    if s.startswith("ride"): sh("shell", "am", "force-stop", PKG)
sh("shell", "pm", "clear", PKG)
for p in ["ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "POST_NOTIFICATIONS", "ACTIVITY_RECOGNITION", "READ_CALENDAR"]:
    sh("shell", "pm", "grant", PKG, "android.permission." + p)
