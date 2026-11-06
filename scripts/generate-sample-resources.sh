#!/bin/bash
# Regenerate the setup sample's preview resources from its actual document.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
modules=$(mktemp -d "${TMPDIR:-/tmp}/codebeige-resources.XXXXXX")
trap 'rm -rf "$modules"' EXIT
sources="$repo/Package/BeigeKit/Sources"
swiftc -emit-library -emit-module -module-name BeigeBrand "$repo/Package/BeigeEnvironment/Sources/BeigeBrand"/*.swift -o "$modules/libBeigeBrand.dylib" -emit-module-path "$modules/BeigeBrand.swiftmodule"
swiftc -emit-library -emit-module -module-name ClassicIcons -I "$modules" -L "$modules" -lBeigeBrand "$sources"/ClassicIcons/*.swift -o "$modules/libClassicIcons.dylib" -emit-module-path "$modules/ClassicIcons.swiftmodule"
swiftc -emit-library -emit-module -module-name BeigeModels -I "$modules" -L "$modules" -lBeigeBrand -lClassicIcons "$sources"/BeigeModels/*.swift -o "$modules/libBeigeModels.dylib" -emit-module-path "$modules/BeigeModels.swiftmodule"
swiftc -emit-library -emit-module -module-name CUIvEncoding -I "$modules" -L "$modules" -lClassicIcons -lBeigeModels "$sources"/CUIvEncoding/*.swift -o "$modules/libCUIvEncoding.dylib" -emit-module-path "$modules/CUIvEncoding.swiftmodule"
swiftc -emit-library -emit-module -module-name RezGeneration -I "$modules" -L "$modules" -lBeigeBrand -lClassicIcons -lBeigeModels -lCUIvEncoding "$sources"/RezGeneration/*.swift -o "$modules/libRezGeneration.dylib" -emit-module-path "$modules/RezGeneration.swiftmodule"
cat > "$modules/main.swift" <<'SWIFT'
import BeigeModels
import Foundation
import RezGeneration
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let project = try JSONDecoder().decode(BeigeProject.self, from: Data(contentsOf: input))
let output = input.deletingLastPathComponent().appendingPathComponent("Generated")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
try ResourceDataGenerator.generate(from: project).write(to: output.appendingPathComponent("ResourceData.cpp"), atomically: true, encoding: .utf8)
SWIFT
swiftc -I "$modules" -L "$modules" -lBeigeBrand -lClassicIcons -lBeigeModels -lCUIvEncoding -lRezGeneration -Xlinker -rpath -Xlinker "$modules" "$modules/main.swift" -o "$modules/generate"
"$modules/generate" "$repo/setup/sample/BeigeSample.beige"
