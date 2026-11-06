import BeigeEnvironment
import Foundation

struct Failure: Encodable {
  let schemaVersion = 1
  let error: String
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

func output<T: Encodable>(_ value: T) throws {
  let data = try encoder.encode(value)
  FileHandle.standardOutput.write(data)
  FileHandle.standardOutput.write(Data("\n".utf8))
}

let args = Array(CommandLine.arguments.dropFirst())
if args == ["--help"] || args == ["help"] {
  print(
    """
    Usage: codebeige-setup doctor [--manifest /absolute/path/environment.json]

    Read-only JSON inventory; never installs software or runs configured binaries.
    Default manifest: \(EnvironmentManifest.defaultURL.path)
    Exit 0: all inventory checks pass (capabilities remain unverified).
    Exit 1: one or more inventory checks failed.
    Exit 2: missing/invalid manifest or invalid arguments.
    """)
  exit(0)
}

do {
  let url: URL
  if args == ["doctor"] {
    url = EnvironmentManifest.defaultURL
  } else if args.count == 3, args[0] == "doctor", args[1] == "--manifest",
    args[2].hasPrefix("/")
  {
    url = URL(fileURLWithPath: args[2])
  } else {
    try output(
      Failure(error: "Use codebeige-setup doctor [--manifest /absolute/path/environment.json]."))
    exit(2)
  }
  let report = EnvironmentDoctor.inspect(try EnvironmentManifest.load(from: url))
  try output(report)
  exit(report.checks.allSatisfy(\.available) ? 0 : 1)
} catch {
  try? output(Failure(error: error.localizedDescription))
  exit(2)
}
