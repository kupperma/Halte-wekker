# PROBE ONLY (never merged): the trip dock (D6), before and after, on the emulator.
import os, subprocess, sys, time
OUT = sys.argv[1]; PKG = sys.argv[2]; TAG = sys.argv[3] if len(sys.argv) > 3 else "light"
os.makedirs(OUT, exist_ok=True)
def sh(*a): return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=90).stdout
def shot(name):
    p = f"{OUT}/{TAG}-{name}.png"
    with open(p, "wb") as f: f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout)
    sh("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    with open(f"{OUT}/{TAG}-{name}.xml", "w") as f: f.write(sh("shell", "cat", "/sdcard/ui.xml"))
    print("shot", p, flush=True)
sh("shell", "am", "force-stop", PKG)
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "dock"); time.sleep(30)
shot("dock")
time.sleep(20); shot("dock-later")
import re
x = sh("shell", "cat", "/sdcard/ui.xml")
m = re.search(r'content-desc="More[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x) or re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"[^>]*content-desc="More', x)
if m:
    a, b, c, d = map(int, m.groups()); sh("shell", "input", "tap", str((a + c) // 2), str((b + d) // 2)); time.sleep(2); shot("dock-more")
    sh("shell", "input", "keyevent", "4"); time.sleep(2)
sh("shell", "input", "swipe", "540", "1900", "540", "900", "400"); time.sleep(4); shot("dock-open")
sh("shell", "input", "swipe", "540", "1500", "540", "500", "400"); time.sleep(3); shot("dock-open-up")
