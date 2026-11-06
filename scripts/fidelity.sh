#!/bin/sh
# Measures the native preview against the emulator, on the Gallery sample:
# builds Gallery for the Mac and for the preview, runs the preview's snapshot
# tests, then plays the same scene in the test emulator and scores each
# screen against the preview's (scripts/emulator-scene.py). Extra arguments
# go to emulator-scene.py: --update-baseline, --fresh, --stop.
set -e
cd "$(dirname "$0")/.."
app=Samples/Gallery
python3 setup/project.py build "$app" >/dev/null
python3 setup/project.py preview "$app" >/dev/null
ctest --test-dir "$app/build-beige-preview" --output-on-failure
python3 scripts/emulator-scene.py "$app/build-beige-debug/Gallery.APPL" "$app/Tests/gallery.scene" \
  --output "$app/build-beige-preview/Fidelity" --references "$app/Tests/References" \
  --compare "$app/build-beige-preview/classic-sdk/classic-snapshot" "$@"
