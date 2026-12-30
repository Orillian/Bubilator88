#!/bin/bash
# Run the app's unit tests, and under Thread Sanitizer the thread tests CI runs
# plus those of the AI upscaler, without leaving a trace in the user's own data.
#
# The test host is the real app, so it reads and writes the real save states and
# settings (resume.b88s, dipSw2Base). Both are copied first and put back after.
#
# Usage: scripts/app_tests.sh [--unit | --tsan]     (default: both)
#
# Builds with ../Bubilator88Core through Bubilator88Dev.xcworkspace. TSan builds
# go to build/tsan so that they never replace the app in build/Products.
set -uo pipefail
cd "$(dirname "$0")/.."

unit=1 tsan=1
case "${1:-}" in
  "") ;;
  --unit) tsan=0 ;;
  --tsan) unit=0 ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac

if pgrep -xq Bubilator88; then
  echo "Bubilator88 is running. Quit it first: its data cannot be put back while it is in use." >&2
  exit 2
fi

DOMAIN=com.bubio.Bubilator88
SAVES="$HOME/Library/Application Support/Bubilator88/SaveStates"
ROOT="${BUBILATOR88_BACKUP_DIR:-/Volumes/CrucialX6/workspace/Bubilator88-backups}"
[ -d "$ROOT" ] || ROOT="$PWD/build/test-backups"
BACKUP="$ROOT/app-tests-$(date +%Y%m%d-%H%M%S)"
LOGS="$PWD/build/app-tests"
mkdir -p "$BACKUP" "$LOGS" || exit 1
if [ -d "$SAVES" ]; then cp -Rp "$SAVES" "$BACKUP/SaveStates" || exit 1; fi
defaults export "$DOMAIN" "$BACKUP/defaults.plist" || exit 1

restore() {
  trap - EXIT INT TERM
  python3 - "$DOMAIN" "$BACKUP" "$SAVES" <<'PY'
import datetime, filecmp, json, pathlib, plistlib, shutil, subprocess, sys
domain, backup, saves = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
old = plistlib.loads((backup / "defaults.plist").read_bytes())
def current():
    return plistlib.loads(subprocess.check_output(["defaults", "export", domain, "-"]))
def plain(value):
    # JSON settings are rewritten with their keys in another order, and an
    # exported date has no fractions of a second.
    if isinstance(value, datetime.datetime):
        return value.replace(microsecond=0)
    try:
        return json.loads(value) if isinstance(value, bytes) else value
    except ValueError:
        return value
def changed(new):
    return [k for k in sorted(old.keys() | new.keys()) if plain(old.get(k)) != plain(new.get(k))]
keys = changed(current())
if keys:
    subprocess.check_call(["defaults", "import", domain, str(backup / "defaults.plist")])
    for key in current().keys() - old.keys():
        subprocess.check_call(["defaults", "delete", domain, key])
    left = changed(current())
    print("settings put back:", ", ".join(keys), "| STILL DIFFERENT: " + ", ".join(left) if left else "")
copy = backup / "SaveStates"
for f in sorted(copy.rglob("*")) if copy.is_dir() else []:
    target = saves / f.relative_to(copy)
    if f.is_file() and not (target.is_file() and filecmp.cmp(f, target, shallow=False)):
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, target)
        print("save state put back:", f.relative_to(copy))
for f in sorted(saves.rglob("*")) if copy.is_dir() else []:
    if f.is_file() and not (copy / f.relative_to(saves)).exists():
        print("new file, left in place:", f)
same = all(filecmp.cmp(f, saves / f.relative_to(copy), shallow=False)
           for f in copy.rglob("*") if f.is_file()) if copy.is_dir() else True
sys.exit(0 if same and not changed(current()) else 1)
PY
  # The copy has done its job only once everything is known to match it.
  if [ $? -eq 0 ]; then rm -rf "$BACKUP"; else echo "NOT FULLY RESTORED. backup: $BACKUP"; fi
}
trap restore EXIT
trap 'exit 130' INT TERM

common=(-workspace Bubilator88Dev.xcworkspace -scheme Bubilator88
        -configuration Debug -destination platform=macOS)
unit_args=(-only-testing:Bubilator88Tests)
tsan_args=(-derivedDataPath "$PWD/build/tsan" SYMROOT="$PWD/build/tsan/Products"
           OBJROOT="$PWD/build/tsan/Intermediates" -enableThreadSanitizer YES
           -only-testing:Bubilator88Tests/EmulationLoopTests
           -only-testing:Bubilator88Tests/FramePublisherTests
           -only-testing:Bubilator88Tests/AIUpscalerSkipTests)
TSAN_EXPECTED=$(sed -n 's/^ *EXPECTED=\([0-9]*\)$/\1/p' .github/workflows/host-thread-tests.yml)

build() { # name, args...
  local name=$1; shift
  if ! xcodebuild build-for-testing "${common[@]}" "$@" > "$LOGS/$name-build.log" 2>&1; then
    echo "$name: BUILD FAILED ($LOGS/$name-build.log)"
    grep -E "error:" "$LOGS/$name-build.log" | sort -u | head -20
    return 1
  fi
}

# xcodebuild -only-testing succeeds even when nothing matched, so count the tests.
run() { # name, minimum number of tests, args...
  local name=$1 minimum=$2 log="$LOGS/$1.log" status passed; shift 2
  rm -f "$LOGS/$name-race".*
  # Exit rather than abort on a race: an abort puts up macOS's crash dialog.
  TEST_RUNNER_TSAN_OPTIONS="halt_on_error=1:abort_on_error=0:exitcode=66:log_path=$LOGS/$name-race" \
    xcodebuild test-without-building "${common[@]}" "$@" > "$log" 2>&1
  status=$?
  passed=$(grep -E "^Test case '.*' passed" "$log" | sed "s/ on '.*//" | sort -u | wc -l | tr -d ' ')
  if [ $status -eq 0 ] && [ "$passed" -ge "$minimum" ]; then
    echo "$name: PASS ($passed tests)"
    return 0
  fi
  echo "$name: FAIL (exit $status, $passed passed, at least $minimum expected; $log)"
  grep -E "^Test case '.*' failed" "$log" | sort -u | head -20
  cat "$LOGS/$name-race".* 2>/dev/null | grep -E "^SUMMARY" | sort -u
  grep -qE "failed on .*\(0\.000 seconds\)" "$log" &&
    echo "  Many failures at 0.000 seconds mean the app crashed: see ~/Library/Logs/DiagnosticReports."
  return 1
}

failed=0 unit_pid="" tsan_pid=""
if [ $unit = 1 ]; then build unit "${unit_args[@]}" & unit_pid=$!; fi
if [ $tsan = 1 ]; then build tsan "${tsan_args[@]}" & tsan_pid=$!; fi
if [ -n "$unit_pid" ]; then wait $unit_pid || { failed=1; unit=0; }; fi
if [ -n "$tsan_pid" ]; then wait $tsan_pid || { failed=1; tsan=0; }; fi
# One at a time: both run the app on the same data.
if [ $unit = 1 ]; then run unit 1 "${unit_args[@]}" || failed=1; fi
if [ $tsan = 1 ]; then run tsan "${TSAN_EXPECTED:-11}" "${tsan_args[@]}" || failed=1; fi
exit $failed
