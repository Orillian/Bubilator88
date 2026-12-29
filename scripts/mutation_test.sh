#!/bin/bash
# Mutation-test source files of the core: change one operator at a time and
# report the changes that no unit test notices.
#
#   scripts/mutation_test.sh Sources/Z80/Z80+ALU.swift [more files or folders]
#
# Paths are relative to the core. Prefer files to folders: every mutant adds a
# copy of the function it is in, so a folder can take very long to build.
#
# The core is copied to build/mutation/core and only the copy is touched, so
# uncommitted changes are tested too. The copy keeps the results of earlier
# runs: after adding a test, run the same file again. Reports are written to
# build/mutation/reports/<file>.{html,json}.
#
# A survivor is a gap in the unit tests, not a bug. In a large switch, an
# instruction that no test runs is reported as survived, not as "no coverage":
# the tool records coverage per function.
#
# Environment:
#   BUBILATOR88_CORE_DIR  the core clone (default: ../Bubilator88Core)
#   MUTATION_JOBS         mutants tested at once (default: 4)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE_DIR="${BUBILATOR88_CORE_DIR:-$REPO_ROOT/../Bubilator88Core}"
JOBS="${MUTATION_JOBS:-4}"
WORK="$REPO_ROOT/build/mutation"
TOOL_PACKAGE="$REPO_ROOT/tools/mutation"

if [ $# -eq 0 ]; then
  echo "usage: scripts/mutation_test.sh <path in the core> [...]" >&2
  exit 64
fi
for path in "$@"; do
  if [[ "$path" != Sources/* || ! -e "$CORE_DIR/$path" ]]; then
    echo "error: '$path' is not a path under Sources/ in $CORE_DIR" >&2
    exit 66
  fi
done
if ! grep -q '"ScreenRendererDifferentialTests"' "$CORE_DIR/Package.swift"; then
  echo "error: the core has no ScreenRendererDifferentialTests target; update the clone" >&2
  exit 69
fi

swift build -c release --package-path "$TOOL_PACKAGE" --product swift-mutation-testing
TOOL="$(swift build -c release --package-path "$TOOL_PACKAGE" --show-bin-path)/swift-mutation-testing"

mkdir -p "$WORK/core" "$WORK/reports"
rsync -a --delete --exclude .build --exclude .git --exclude .swift-mutation-testing-cache \
  "$CORE_DIR/" "$WORK/core/"

for path in "$@"; do
  name="$(basename "$path" .swift)"
  # The renderer comparison takes about 30 seconds, longer than the rest
  # together, and checks nothing but ScreenRenderer.
  if [ -n "$(find "$CORE_DIR/$path" -name ScreenRenderer.swift)" ]; then
    tests=(--timeout 180)
  else
    tests=(--target Bubilator88CoreTests --timeout 60)
  fi
  "$TOOL" "$WORK/core" --sources-path "$WORK/core/$path" --operator-tier experimental \
    --concurrency "$JOBS" --build-timeout 600 "${tests[@]}" \
    --output "$WORK/reports/$name.json" --html-output "$WORK/reports/$name.html"
done
