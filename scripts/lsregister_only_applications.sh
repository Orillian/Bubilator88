#!/bin/bash
# Leaves /Applications/Bubilator88.app as the only registered copy, so widget
# `bubilator88://` links and Open With reach the installed app rather than a
# Debug build in DerivedData, build/ or a worktree. Only LaunchServices'
# registration is removed; no file is touched. A later Xcode build registers
# its product again, so rerun this afterwards.
#
# Usage: scripts/lsregister_only_applications.sh [--dry-run]
set -euo pipefail

KEEP="/Applications/Bubilator88.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
dry_run=0
[[ "${1:-}" == "--dry-run" ]] && dry_run=1

[[ -d "$KEEP" ]] || { echo "error: $KEEP not found" >&2; exit 1; }

paths=$("$LSREGISTER" -dump 2>/dev/null \
  | grep -E '^path:' | grep -E '/Bubilator88\.app \(0x' \
  | sed -E 's/^path:[[:space:]]+//; s/ \(0x[0-9a-f]+\)$//' \
  | grep -vxF "$KEEP" | sort -u || true)

while IFS= read -r p; do
  [[ -n "$p" ]] || continue
  echo "unregister: $p"
  (( dry_run )) || "$LSREGISTER" -u "$p" || true
done <<< "$paths"

(( dry_run )) || "$LSREGISTER" -f "$KEEP"

echo -n "bubilator88:// opens: "
swift -e 'import AppKit; print(NSWorkspace.shared.urlForApplication(toOpen: URL(string: "bubilator88://resume")!)?.path ?? "none")'
