#!/bin/bash
set -euo pipefail
bootstrap_dir="$HOME/Library/Logs/Code Beige"
mkdir -p "$bootstrap_dir"
bootstrap_log="$bootstrap_dir/bootstrap-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
exec > >(tee -a "$bootstrap_log") 2>&1
printf 'Code Beige setup bootstrap: %s\nLog: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$bootstrap_log"
if ! /usr/bin/xcrun --find clang; then
  echo 'Install Apple Command Line Tools: xcode-select --install. Complete the macOS dialog, then rerun.' >&2
  exit 1
fi
exec /usr/bin/python3 "$(cd "$(dirname "$0")" && pwd)/setup.py" "$@"
