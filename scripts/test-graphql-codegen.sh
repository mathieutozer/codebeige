#!/bin/bash
# Compile and exercise the bundled generator independently of editor dependencies.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
temporary=$(mktemp -d "${TMPDIR:-/tmp}/codebeige-codegen-test.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
cat > "$temporary/main.swift" <<'SWIFT'
import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let temp = URL(fileURLWithPath: CommandLine.arguments[2])
let sample = root.appendingPathComponent("Samples/StarWars/graphql")
let schema = try GraphQLSchema.fromIntrospection(Data(contentsOf: sample.appendingPathComponent("schema.json")))
let source = try String(contentsOf: sample.appendingPathComponent("Film.fragment.graphql"), encoding: .utf8)
  + "\n" + String(contentsOf: sample.appendingPathComponent("AllFilms.query.graphql"), encoding: .utf8)
let fixture = temp.appendingPathComponent("operations")
try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
try source.write(to: fixture.appendingPathComponent("operations.graphql"), atomically: true, encoding: .utf8)
let legacy = try GraphQLDocument.load(from: fixture)
precondition(legacy.operations.count == 1 && legacy.fragments.count == 1)
try source.write(to: fixture.appendingPathComponent("AllFilms.query.graphql"), atomically: true, encoding: .utf8)
let split = try GraphQLDocument.load(from: fixture)
precondition(split.operations.count == 1 && split.fragments.count == 1, "Combined editor output was parsed twice")
let files = try CppGenerator(schema: schema, document: split, namespace: "StarWars", useJSONCodable: false).generate()
precondition(files.headers.contains { $0.filename == "Film.generated.h" })
precondition(files.implementations.contains { $0.filename == "Film.generated.cpp" })
let operations = files.headers.first { $0.filename == "Operations.generated.h" }!.content
precondition(operations.contains("query AllFilms") && operations.contains("openingCrawl") && !operations.contains("...Film"), "Query did not inline its fragment selections")
print("PASS: legacy and split operations generate once, with expanded fragment selections")
SWIFT
swiftc "$repo"/Package/BeigeKit/Sources/GraphQLEditor/Codegen/*.swift "$temporary/main.swift" -o "$temporary/check"
"$temporary/check" "$repo" "$temporary"
