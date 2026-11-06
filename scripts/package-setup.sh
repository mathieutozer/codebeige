#!/bin/bash
# Refresh the app's versioned offline agent bundle after changing installer or SDK sources.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
sdk=${1:-"$repo/ClassicSDK"}
if [[ ! -f "$sdk/cmake/ClassicApplications.cmake" ]]; then
  echo "No Classic SDK at $sdk. Run: git submodule update --init ClassicSDK" >&2
  exit 1
fi
temporary=$(mktemp -d "${TMPDIR:-/tmp}/codebeige-bundle.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
python3 "$repo/setup/build-bundle.py" --sdk "$sdk" --output "$temporary/AgentSetup"
mkdir -p "$repo/App/Resources"
# This directory is generated, never an installation or a developer SDK.
rsync -a --delete "$temporary/AgentSetup/" "$repo/App/Resources/AgentSetup/"
