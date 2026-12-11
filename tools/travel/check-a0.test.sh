#!/bin/sh
# Self-test of tools/travel/check-a0.sh (SPEC A.1, S0 DoD). Builds a throw-away git repo in a temp dir with a copy
# of ios/App/TripManager.swift and checks that the guard catches:
#   1. a deleted `legTo =` line            -> exit 1, "LINE ios/App/TripManager.swift - legTo"
#   2. the same line moved to another func -> exit 1, the "+"/"-" pair, no COUNT for legTo
#   3. the same line moved to another file -> exit 1, "COUNT ios/App/TripManager.swift legTo" and the new file's COUNT
#   4. a harmless change                   -> exit 0, "A0: clean"
#   5. case 1 with the record in the allow file -> exit 0
#   6. an Android `copy(trip = …)` deleted in ride/ -> exit 1, "LINE …/ride/… - trip"; a `trip =` named argument
#      changed outside ride/ is not a record
#   7. (v2.1) a line edited in place that keeps its writes (the S1c setVehicle funnel) -> exit 0
#   8. (v2.1) the same edit with another value for the write                          -> exit 1, the "+"/"-" pair
#      (v2.2: and every write of that hunk, since its code changed beyond the funnel)
#   9. (v2.2) a write kept with the same value while its condition changes            -> exit 1, the "+"/"-" pair
#  10. (v2.2) a write only reflowed over two lines                                    -> exit 0
# and that the pure core folder is left out. Usage: sh tools/travel/check-a0.test.sh (from the repository root).
set -eu
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
check="$here/check-a0.sh"
src="$root/ios/App/TripManager.swift"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail=0
g() { git -C "$tmp/repo" -c user.name=a0-test -c user.email=a0-test@example.invalid -c commit.gpgsign=false "$@"; }

mkdir -p "$tmp/repo/ios/App"
g init -q
cp "$src" "$tmp/repo/ios/App/TripManager.swift"
g add -A && g commit -q -m base
g branch -q base

# The line `legTo = arr` (a whole-line write of an A0 field) and the line number of the first `func` after it.
n=$(grep -nE '^[[:space:]]*legTo[[:space:]]*=[[:space:]]*arr[[:space:]]*$' "$src" | head -1 | cut -d: -f1)
[ -n "$n" ] || { echo "check-a0.test: no 'legTo = arr' line in TripManager.swift"; exit 1; }
line=$(sed -n "${n}p" "$src")
f=$(awk -v N="$n" 'NR > N && /^[[:space:]]*((private|fileprivate|public|internal|static|override|final|@[A-Za-z]+)[[:space:]]+)*func /{print NR; exit}' "$src")
[ -n "$f" ] || { echo "check-a0.test: no func after line $n"; exit 1; }

run() { # $1 = name, $2 = want exit, $3.. = grep -F needles (prefix "!" = must not appear); allow file in $ALLOW
  name=$1; want=$2; shift 2
  set +e
  got=$(cd "$tmp/repo" && sh "$check" "${BASE:-base}" HEAD "${ALLOW:-/nonexistent}" 2>&1); code=$?
  set -e
  ok=1
  [ "$code" = "$want" ] || ok=0
  for needle in "$@"; do
    case "$needle" in
      !*) printf '%s\n' "$got" | grep -qF -- "${needle#!}" && ok=0 ;;
      *) printf '%s\n' "$got" | grep -qF -- "$needle" || ok=0 ;;
    esac
  done
  if [ $ok = 1 ]; then echo "ok   $name"; else echo "FAIL $name (exit $code, want $want)"; printf '%s\n' "$got" | sed 's/^/     /'; fail=1; fi
}
reset() { g checkout -q -f base 2>/dev/null; g checkout -q -B work base; }

# 1. delete the write
reset
drop() { (cd "$tmp/repo" && sed "${n}d" ios/App/TripManager.swift > t && mv t ios/App/TripManager.swift); }
drop
g commit -q -am "delete legTo write"
run "deleted write" 1 "LINE ios/App/TripManager.swift - legTo" "COUNT ios/App/TripManager.swift legTo"

# 2. move it into the next function (same file)
reset
(cd "$tmp/repo" && awk -v N="$n" -v F="$f" -v L="$line" 'NR == N {next} {print} NR == F {print L}' ios/App/TripManager.swift > t && mv t ios/App/TripManager.swift)
g commit -q -am "move legTo write"
run "moved in file" 1 "LINE ios/App/TripManager.swift - legTo" "LINE ios/App/TripManager.swift + legTo" "!COUNT ios/App/TripManager.swift legTo"

# 3. move it into another file
reset
drop
(cd "$tmp/repo" && printf 'extension TripManager {\n    func moved(_ arr: Date?) {\n%s\n    }\n}\n' "$line" > ios/App/Moved.swift)
g add -A && g commit -q -m "move legTo write to another file"
run "moved to another file" 1 "COUNT ios/App/TripManager.swift legTo" "COUNT ios/App/Moved.swift legTo 0->1"

# 4. a harmless change, and the same write inside the pure core (left out)
reset
(cd "$tmp/repo" && printf '\n// a comment that says legTo = nil\n' >> ios/App/TripManager.swift && mkdir -p ios/App/TravelCore && printf 'struct T { var index = 0; mutating func f() { index = 1; legTo = 2 } }\n' > ios/App/TravelCore/TCX.swift)
g add -A && g commit -q -m "harmless"
run "harmless change" 0 "A0: clean"

# 5. the deleted write, allowed by a named user decision
reset
drop
g commit -q -am "delete legTo write (U9)"
b=$(cd "$tmp/repo" && git show base:ios/App/TripManager.swift | grep -cE '(^|[^A-Za-z0-9_])legTo[[:space:]]*([-+]?=[^=])' || true)
printf '# test\ns7 U9 LINE ios/App/TripManager.swift - legTo\ns7 U9 COUNT ios/App/TripManager.swift legTo %s->%s\n' "$b" "$((b - 1))" > "$tmp/allow.txt"
ALLOW="$tmp/allow.txt" run "allowed by a decision" 0 "A0: clean"

# 6. Android: the whole trip replaced in ride/ is a wake-target write; a `trip =` argument elsewhere is not
reset
ride=android/app/src/main/java/nl/haltewekker/ride/RideX.kt
card=android/app/src/main/java/nl/haltewekker/friends/CardX.kt
(cd "$tmp/repo" && mkdir -p "$(dirname "$ride")" "$(dirname "$card")" \
  && printf 'fun f() {\n    RideStore.update(this) { it.copy(trip = PlatformWatch.applied(it.trip, a)) }\n}\n' > "$ride" \
  && printf 'val c = TripCard(trip = t)\n' > "$card")
g add -A && g commit -q -m "android base"
g branch -q -f base2
(cd "$tmp/repo" && printf 'fun f() {\n}\n' > "$ride" && printf 'val c = TripCard(trip = u)\n' > "$card")
g commit -q -am "drop the trip write, change a trip argument"
BASE=base2 run "android trip write" 1 "LINE $ride - trip" "COUNT $ride trip 1->0" "!CardX.kt"

# 7. (v2.1) an A0 write kept in place while the line around it changes: not a record
reset
(cd "$tmp/repo" && mkdir -p "$(dirname "$ride")" \
  && printf 'fun f() {\n    RideStore.update(this) { it.copy(offWords = null, offLooking = false, vehicleTripId = id, vehicleLine = line) }\n    RideStore.update(this) { it.copy(index = it.index + 1, phase = Phase.SLEEPING, vehicleTripId = null,\n        eta = null) }\n}\n' > "$ride")
g add -A && g commit -q -m "android base 3"
g branch -q -f base3
(cd "$tmp/repo" && printf 'fun f() {\n    RideStore.update(this) { setVehicle(it.copy(offWords = null, offLooking = false), id, line, null, VehicleSource.BY_GPS) }\n    RideStore.update(this) { setVehicle(it.copy(index = it.index + 1, phase = Phase.SLEEPING,\n        eta = null), null, null, null, VehicleSource.NONE) }\n}\n' > "$ride")
g commit -q -am "funnel the vehicle writes"
BASE=base3 run "edited in place, writes kept" 0 "A0: clean"

# 8. (v2.1) the same edit, but a write gets another value: still a record
(cd "$tmp/repo" && sed 's/offWords = null, offLooking/offWords = "x", offLooking/' "$ride" > t && mv t "$ride")
g commit -q -am "another value"
BASE=base3 run "edited in place, value changed" 1 "LINE $ride - offWords" "LINE $ride + offWords" "LINE $ride - eta" "LINE $ride + eta"

# 9. (v2.2) the same write under another condition: its value is kept but when it runs is not, so it is a record
reset
(cd "$tmp/repo" && mkdir -p "$(dirname "$ride")" \
  && printf 'fun g() {\n    if (live) RideStore.update(this) { it.copy(eta = null, note = 1) }\n}\n' > "$ride")
g add -A && g commit -q -m "android base 4"
g branch -q -f base4
(cd "$tmp/repo" && printf 'fun g() {\n    if (!live) RideStore.update(this) { it.copy(eta = null, note = 1) }\n}\n' > "$ride")
g commit -q -am "another condition"
BASE=base4 run "kept value, condition changed" 1 "LINE $ride - eta" "LINE $ride + eta"

# 10. (v2.2) the same write reflowed over two lines: the code is the same, not a record
reset
g checkout -q -B work base4
(cd "$tmp/repo" && printf 'fun g() {\n    if (live) RideStore.update(this) {\n        it.copy(eta = null,   note = 1)\n    }\n}\n' > "$ride")
g commit -q -am "reflowed"
BASE=base4 run "reflowed only" 0 "A0: clean"

[ $fail = 0 ] && echo "check-a0.test: all passed" || { echo "check-a0.test: FAILED"; exit 1; }
