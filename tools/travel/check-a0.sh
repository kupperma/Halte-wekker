#!/bin/sh
# tools/travel/check-a0.sh v2: rule A0 (SPEC 2.1, Appendix A.1).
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
count() { # $1 = rev, $2 = file, $3 = name
  git show "$1:$2" 2>/dev/null | writes "$3" | wc -l | tr -d ' '
}

out=$(mktemp)
git diff --name-only "$mb" "$head" -- ios/App ios/Shared ios/Widget android/app/src/main/java \
  | grep -E '\.(swift|kt)$' | grep -Ev "$CORE" | while read -r f; do
  for n in $(names_for "$f"); do
    git diff -U0 "$mb" "$head" -- "$f" | grep -E '^[+-]' | grep -Ev '^(\+\+\+|---)' | writes "$n" \
      | cut -c1 | sort -u | while read -r sign; do echo "LINE $f $sign $n"; done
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
