# Power-saving build: rules for every builder, reviewer, fixer and shipper

Read this whole file first. Then read PLAN.md (the plan), DECISIONS.md (the owner's standing calls and the
calls made for them), and the levers your wave names in audits.json (each lever has file:symbol, why, risk)
with the verifier's corrections in verify.json (`verdicts[]` by id; the verifier wins on saving, risk and
"already done"; `missed[]` are extra levers with ids miss-L1..L5). All four files are in this folder:
/tmp/claude-0/s/751002447700/scratchpad/power/

## The app and the repo
- Haltewekker: a commute + wake-at-stop app. iOS (SwiftUI, `ios/`), Android (Compose, `android/app/src/main/java/nl/haltewekker/`).
  Shared rule vectors in `docs/*.json` and `docs/travel/` are checked by tests on both platforms.
- GitHub repo kupperma/halte-wekker (PUBLIC). Only `gh api` REST works (no `gh pr`, no GraphQL).
- Current main: read it (`git fetch origin main`). The travel core (TravelCore, `docs/travel/`, `tools/travel/`) was
  rebuilt in 17 steps; its checks (`tools/travel/check-a0.sh`, `node tools/travel/check-vectors.mjs`) must stay clean.
  `check-a0` guards writes to wake/alarm inputs; never weaken it, never add allow lines to `docs/travel/a0-allow.txt`.
  If a power change must touch a guarded wake input, stop and report it instead (shipped=false, reason).

## Hard product limits (any change that breaks one is wrong, however much it saves)
1. The wake alarm never rings later, and never less surely. The backup alarm, wake rules, GPS following near the
   stop, the ride's own arrival checks and the Live Activity / ongoing ride notification keep working as now.
2. Never break trips, auto-start, boarding detection, changes, the dock, Plan, Friends or the live link.
3. Android: NO Google Play Services (no Fused Location from Play, no Play Activity Recognition, no Play Geofencing).
   No new Android permissions. iOS: no new entitlements, no new background modes.
4. No loud sound by default.
5. When unsure whether something is safe for the alarm, keep the old behaviour for that case and say so.
6. Every saving rule is plain, testable code (like `RideSaver`), with unit tests; rules both apps share get shared
   vectors in `docs/` (synthetic numbers only), checked by tests on both.
7. UI changes (new rows in Battery & data, notes, labels): invoke the `school-design-rules` skill first and follow it.
   Plain Dutch/English words as the app already uses; match existing screens.

## Privacy (the repo is public)
- Never commit or quote field logs, real dates, real clock times of rides, install ids, run numbers like `line·NNNN`,
  Home/School names, user coordinates, account ids. Tests and vectors use made-up values only.
- Field logs are NOT available in this session (no LOGS_ADMIN_KEY). Do not try to fetch them.
- Shared log lines (opt-in log share) stay scrubbed: no coordinates, no place names, no ids. New log lines follow the
  existing scrub rules and their tests.

## Git
- Work in a git worktree: `/home/user/hw-power-<wave>-<platform>` on branch `claude/power-<wave>-<platform>`, made
  from origin/main (`git -C /home/user/Halte-wekker worktree add /home/user/hw-power-<wave>-<platform> -b claude/power-<wave>-<platform> origin/main`).
  If that worktree already exists, CONTINUE in it (an earlier run of your role may have stopped); if only the remote
  branch exists, check it out from origin and continue.
- Commit often, push your branch often (`git push -u origin <branch>`; retry network errors up to 4 times).
- Never force-push, never rebase, never rewrite pushed history, never delete branches. Push only to your
  `claude/power-*` branch; only the SHIPPER pushes to main, and only as a fast-forward (`git push origin HEAD:main`).
- Never touch remote `claude/ios-0401`. Never merge probe branches.
- Every commit message ends with exactly these two lines (and names no AI model anywhere):
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01YQVPk2m6AuGoLwTqAqVPqw
  ```
- Never commit `android/local.properties`, build output, keystores or secrets.

## Building and testing
- Android, locally: `cp /tmp/claude-0/s/751002447700/scratchpad/android-sdk/local.properties.template android/local.properties`
  then in `android/`: `./gradlew --no-daemon testReleaseUnitTest` (a Gradle init script outside the repo already
  routes downloads through a mirror; on a 429 just retry). Run a single class with `--tests 'nl.haltewekker.X'`.
  CI `android.yml` runs on every push to `claude/**` that touches `android/**`; it must be green.
- iOS: there is no Xcode here. CI `ios.yml` (macOS, `xcodegen` + `xcodebuild test`) runs on every push to `claude/**`
  that touches `ios/**`; it is the gate and must be green. Read failures from the job log:
  `gh api repos/kupperma/halte-wekker/commits/<sha>/check-runs --jq '.check_runs[]|[.name,.status,.conclusion,.details_url]|@tsv'`
  then `gh api repos/kupperma/halte-wekker/actions/jobs/<job_id>/logs`. Push small, compile-safe commits; Swift
  compile errors cost a 15-25 min CI round each, so read the code you call carefully (types, optionals, actor isolation).
  New Swift files under `ios/App` and `ios/Shared` join the app by the `sources: [App, Shared]` glob, but the TEST
  target (`HaltewekkerTests` in `ios/project.yml`) lists app files ONE BY ONE: a new pure rule file and any new
  `../docs/*.json` vector file it tests must be added to that list, or the tests will not compile. Keep pure rules in
  their own small files (Foundation only) so the test target can include them without pulling in UI.
- Wait for CI with a polling loop in one Bash call (e.g. up to 40 min, checking every 60 s), not by guessing.
- Shared vectors: the Android builder writes them first and pushes early; the iOS builder copies `docs/` files
  byte for byte from the Android branch (`git fetch origin claude/power-<wave>-android` then
  `git checkout FETCH_HEAD -- docs/<file>`), and at ship time from main.

## Shipping (shipper role only)
- Android ships first. Steps: merge `origin/main` into the branch; bump `versionName`/`versionCode` in
  `android/app/build.gradle.kts` to the wave's version; commit with subject
  `<plain summary>; Android <ver> (<code>)` and a body starting `Release note (power wave <W>):` with short plain
  bullets (what the user notices; what got cheaper) and one line that the alarm, wake rules, GPS following and the
  ride notification work as before; push the branch; wait for android.yml green on that exact sha; then
  `git push origin HEAD:main` (fast-forward only; if rejected, fetch, merge origin/main again, re-test, retry).
  Wait for android.yml on main and verify the release:
  `gh api repos/kupperma/halte-wekker/releases/tags/android-v<ver> --jq '.tag_name+" "+(.assets|length|tostring)'`.
- iOS ships after Android's ship of the same wave is on main (or Android reported it could not ship). Steps: merge
  `origin/main`, take main's `docs/` shared files byte for byte, bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`
  in `ios/project.yml`, commit `<plain summary>; iOS <ver> (<build>)` with the same release-note body, push, wait
  ios.yml green on that sha, `git push origin HEAD:main` (ff only), wait ios.yml on main, verify:
  `gh api repos/kupperma/halte-wekker/releases/tags/latest-ios --jq '.assets[]|select(.name=="source.json").url' | xargs -I{} gh api -H "Accept: application/octet-stream" {} | grep -o '"version" *: *"[^"]*"' | head -1`
- After shipping, remove your worktree (`git worktree remove`), keep the branch.

## What to return
Return exactly the schema asked. Be honest: list what you did not do in `moved` with why. Never claim CI green or a
release you did not see.
