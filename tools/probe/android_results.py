# PROBE ONLY (never merged): Plan's results, before and after the S3 chart, on the emulator.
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
sh("shell", "am", "start", "-W", "-n", PKG + "/nl.haltewekker.ui.MainActivity", "-e", "probeOpen", "plan"); time.sleep(35)
shot("plan")
sh("shell", "input", "swipe", "800", "1100", "300", "1100", "350"); time.sleep(5); shot("plan-later")
sh("shell", "input", "tap", "540", "1050"); time.sleep(3); shot("plan-tap")
sh("shell", "input", "swipe", "540", "1800", "540", "800", "400"); time.sleep(2); shot("plan-up")
