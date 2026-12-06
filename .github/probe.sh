#!/bin/bash
set -x
P=nl.haltewekker.android.debug
adb install -r -g app/build/outputs/apk/debug/app-debug.apk
adb install -r app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb shell appwidget grantbind --package $P --user 0
mkdir -p shots
RC=0
for MODE in light dark; do
  if [ $MODE = dark ]; then adb shell cmd uimode night yes; else adb shell cmd uimode night no; fi
  sleep 3
  adb shell am instrument -w -e mode $MODE -e class nl.haltewekker.WidgetProbe $P.test/androidx.test.runner.AndroidJUnitRunner | tee shots/instrument-$MODE.txt
  grep -q "OK (1 test)" shots/instrument-$MODE.txt || RC=1
done
adb logcat -d -s WidgetProbe HWWidget AppWidgetHostView > shots/logcat.txt
adb exec-out run-as $P tar c files/shots > shots/shots.tar && (cd shots && tar xf shots.tar && rm shots.tar)
ls -R shots
grep -h "WidgetProbe" shots/logcat.txt | tail -30
exit $RC
