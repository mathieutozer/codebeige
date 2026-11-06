#!/bin/bash
# Generate a real Code Beige template without building the editor or its UI dependencies.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 || -e "$1" ]]; then
  echo "Usage: $0 /absolute/path/to/new/project-directory [project-name] (must not exist)" >&2
  exit 2
fi
case "$1" in /*) ;; *) echo "Use an absolute output path" >&2; exit 2;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
modules=$(mktemp -d "${TMPDIR:-/tmp}/codebeige-generator.XXXXXX")
trap 'rm -rf "$modules"' EXIT
sources="$repo/Package/BeigeKit/Sources"

swiftc -emit-library -emit-module -module-name BeigeModels \
  "$sources"/BeigeModels/*.swift -o "$modules/libBeigeModels.dylib" \
  -emit-module-path "$modules/BeigeModels.swiftmodule"
swiftc -emit-library -emit-module -module-name CUIvEncoding \
  -I "$modules" -L "$modules" -lBeigeModels \
  "$sources"/CUIvEncoding/*.swift -o "$modules/libCUIvEncoding.dylib" \
  -emit-module-path "$modules/CUIvEncoding.swiftmodule"
swiftc -emit-library -emit-module -module-name RezGeneration \
  -I "$modules" -L "$modules" -lBeigeModels -lCUIvEncoding \
  "$sources"/RezGeneration/*.swift -o "$modules/libRezGeneration.dylib" \
  -emit-module-path "$modules/RezGeneration.swiftmodule"
cat > "$modules/main.swift" <<'SWIFT'
import Foundation
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let document = try ProjectTemplateGenerator.generate(
  projectName: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "SDKSmoke",
  creatorCode: "CSMK", outputDirectory: output)
print(document.path)
SWIFT
swiftc -I "$modules" -L "$modules" -lBeigeModels -lCUIvEncoding -lRezGeneration \
  -Xlinker -rpath -Xlinker "$modules" \
  "$sources/BeigeKit/ProjectTemplateGenerator.swift" "$modules/main.swift" \
  -o "$modules/generate"
"$modules/generate" "$1" "${2:-SDKSmoke}"
