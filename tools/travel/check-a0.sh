#!/bin/sh
# tools/travel/check-a0.sh v2.2: rule A0 (SPEC 2.1, Appendix A.1).
# Usage: tools/travel/check-a0.sh [base] [head] [allow-file]
# Prints one record for every added (+) or deleted (-) line that writes an alarm/wake input or a
# wake-target field, and one record for every file whose number of such writes changed (a moved
# write shows up here even when the diff lines look harmless). Exits 1 if a record is not allowed.
# Allow file lines: "<step> <U-id> <record>", for example "s1u U3 LINE ios/App/TripManager.swift + legs".
#
# Three choices on top of the SPEC A.1 text (S0):
# - The diff runs from the merge base of base and head, so changes main made after the branch left
#   it are not counted as this branch's (they were checked when they merged).
# - The pure core (ios/App/TravelCore, android/.../travelcore) is left out: it cannot reach a legacy
#   field (TravelPurityTest(s): Foundation/kotlin only, no .shared, no legacy imports), and its own
#   frame fields share names with the list (to.index, ride.distance), which would read as writes.
# - Android's trip.rides is also replaced whole ("copy(trip = …)", "RideState(trip = …)"), so `trip` is listed too,
#   for the files under android/.../ride/ only: there every `trip =` is that write, while elsewhere the name is a common
#   named argument (friends, UI) that would read as a wake-target write.
# One more since S1c (v2.1, narrowed in v2.2): a line edited in place that keeps its writes is not a record. Within one
# hunk of the diff, a write deleted on a "-" line and the very same write (the name and its value, to the end of its
# argument, whitespace collapsed) added on a "+" line cancel out, but only when the hunk's "-" code and "+" code are the
# same once whitespace, whole-line comments and the S1c vehicle funnel are left out: `setVehicle(`, its trailing
# `, <trip>, <line>, <isTrain>, VehicleSource.X)`, and `vehicleTripId/vehicleLine/vehicleSource/vehicleIsTrain = <value>`
# arguments (for example `it.copy(offWords = null, vehicleTripId = id)` -> `setVehicle(it.copy(offWords = null), id, l,
# t, VehicleSource.BY_GPS)`). Any other change in the hunk (a condition, a value, another argument: v2.2) and every write
# in it counts. A write moved to another hunk (another function) or file, deleted, added or given another value is still
# a record, and the COUNT check is unchanged. A0_VERBOSE=1 prints the cancelled writes as "KEPT <file> <name> <write>".
set -eu
export LC_ALL=C
base=${1:-origin/main}
head=${2:-HEAD}
allow=${3:-docs/travel/a0-allow.txt}
mb=$(git merge-base "$base" "$head")

IOS='rideEta legTo legFrom legArrival shownArrival wakeLive wakeRoute distance notStopping etaPick legs route index wakeKm'
AND='eta shownEta shownArrival legArrival wakeLive wakeRoute distance offWords rides index busKm trainKm wakeKm'
AND_RIDE='trip'
CORE='^(ios/App/TravelCore/|android/app/src/main/java/nl/haltewekker/travelcore/)'

# A write of NAME: "NAME =", "NAME +=", "NAME -=", ".NAME =", Kotlin "copy(NAME = …)", or a mutating call
# "NAME.append(" / ".insert(" / ".remove…(" / ".add…(" / ".clear(" / ".set(". Declarations
# ("let/var/val NAME") and comparisons ("==") are not writes.
writes() { # $1 = name; reads lines on stdin
  grep -E "(^|[^A-Za-z0-9_])$1[[:space:]]*([-+]?=[^=]|\\.(append|insert|remove[A-Za-z]*|add[A-Za-z]*|clear|set)\\()" \
    | grep -Ev "(let|var|val)[[:space:]]+$1([^A-Za-z0-9_]|$)" | grep -Ev '^[+-]?[[:space:]]*//' || true
}
names_for() {
  case "$1" in
    ios/*) echo "$IOS" ;;
    android/app/src/main/java/nl/haltewekker/ride/*) echo "$AND $AND_RIDE" ;;
    android/*) echo "$AND" ;;
  esac
}
# The signs ("+", "-") of the diff lines (git diff -U0 on stdin) that write $1, after the in-place rule above: per hunk,
# each write is cut out as the name and its value (to a top-level "," ";" or closing bracket), and, when the hunk's "-"
# and "+" code are the same but for the funnel (same()), the "-" and "+" writes of that hunk cancel one for one. Lines
# left out by writes() (declarations, whole-line comments) count nothing.
signs() { # $1 = name, $2 = file (for KEPT lines)
  awk -v N="$1" -v F="$2" -v V="${A0_VERBOSE:-0}" '
    function frag(s, p,   i, c, d, q, o) {
      d = 0; q = ""; o = ""
      for (i = p; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q != "") { o = o c; if (c == "\\") { i++; o = o substr(s, i, 1) } else if (c == q) q = ""; continue }
        if (c == "\"" || c == "\047") { q = c; o = o c; continue }
        if (c == "(" || c == "[" || c == "{") d++
        else if (c == ")" || c == "]" || c == "}") { if (d == 0) break; d-- }
        else if ((c == "," || c == ";") && d == 0) break
        o = o c
      }
      gsub(/[[:space:]]+/, " ", o); sub(/ $/, "", o)
      return o
    }
    # The code of a hunk side, whitespace left out except one space between two identifier characters; string and
    # character literals kept as written.
    function norm(s,   i, c, d, q, o, sp) {
      o = ""; q = ""; sp = 0
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q != "") { o = o c; if (c == "\\") { i++; o = o substr(s, i, 1) } else if (c == q) q = ""; continue }
        if (c ~ /[[:space:]]/) { sp = 1; continue }
        if (sp && o ~ /[A-Za-z0-9_]$/ && c ~ /[A-Za-z0-9_]/) o = o " "
        sp = 0
        if (c == "\"" || c == "\047") q = c
        o = o c
      }
      return o
    }
    # The S1c vehicle funnel left out: `setVehicle(x, trip, line, isTrain, VehicleSource.X)` reads as x, and the vehicle
    # fields given to copy() as no argument.
    function funnel(s) {
      gsub(/setVehicle\(/, "", s)
      gsub(/\),[^,(){}]+,[^,(){}]+,[^,(){}]+,VehicleSource\.[A-Z_]+\)/, ")", s)
      gsub(/,vehicle(TripId|Line|Source|IsTrain)=[^=,(){}][^,(){}]*/, "", s)
      gsub(/\(vehicle(TripId|Line|Source|IsTrain)=[^=,(){}][^,(){}]*,/, "(", s)
      return s
    }
    function flush(   k, same) {
      same = (funnel(norm(mt)) == funnel(norm(pt)))
      for (k in minus) {
        if (same) while (minus[k] > 0 && plus[k] > 0) { minus[k]--; plus[k]--; if (V == "1") print "KEPT " F " " N " " k > "/dev/stderr" }
        if (minus[k] > 0) out["-"] = 1
      }
      for (k in plus) if (plus[k] > 0) out["+"] = 1
      split("", minus); split("", plus); mt = ""; pt = ""
    }
    BEGIN {
      w = "(^|[^A-Za-z0-9_])" N "[[:space:]]*([-+]?=[^=]|\\.(append|insert|remove[A-Za-z]*|add[A-Za-z]*|clear|set)\\()"
      dcl = "(let|var|val)[[:space:]]+" N "([^A-Za-z0-9_]|$)"
    }
    /^@@/ { flush(); next }
    /^(\+\+\+|---)/ { next }
    /^[-+]/ {
      sg = substr($0, 1, 1); s = substr($0, 2)
      if (s !~ /^[[:space:]]*(\/\/|\*|\/\*)/) { if (sg == "-") mt = mt " " s; else pt = pt " " s }
      if (s ~ /^[[:space:]]*\/\// || s ~ dcl) next
      off = 0
      while (match(substr(s, off + 1), w)) {
        st = off + RSTART
        if (substr(s, st, length(N)) != N) st++
        k = frag(s, st)
        if (sg == "-") minus[k]++; else plus[k]++
        off = off + RSTART + RLENGTH - 1
      }
    }
    END { flush(); for (x in out) print x }'
}
count() { # $1 = rev, $2 = file, $3 = name
  git show "$1:$2" 2>/dev/null | writes "$3" | wc -l | tr -d ' '
}

out=$(mktemp)
git diff --name-only "$mb" "$head" -- ios/App ios/Shared ios/Widget android/app/src/main/java \
  | grep -E '\.(swift|kt)$' | grep -Ev "$CORE" | while read -r f; do
  for n in $(names_for "$f"); do
    git diff -U0 "$mb" "$head" -- "$f" | signs "$n" "$f" | sort -u | while read -r sign; do echo "LINE $f $sign $n"; done
    b=$(count "$mb" "$f" "$n"); h=$(count "$head" "$f" "$n")
    [ "$b" = "$h" ] || echo "COUNT $f $n $b->$h"
  done
done | sort -u > "$out"

allowed=$(mktemp)
if [ -f "$allow" ]; then grep -Ev '^[[:space:]]*(#|$)' "$allow" | cut -d' ' -f3- | sort -u > "$allowed"; else : > "$allowed"; fi
bad=$(comm -23 "$out" "$allowed")
rm -f "$out" "$allowed"
if [ -n "$bad" ]; then
  echo "A0: writes of alarm/wake inputs or wake targets changed without a user decision (SPEC 2.1):"
  echo "$bad"
  exit 1
fi
echo "A0: clean"
