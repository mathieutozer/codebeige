import BeigeBrand
import Foundation
import Testing

struct AppFoldersTests {
  @Test func foldersCarryTheNewName() {
    #expect(AppFolders.workspace.lastPathComponent == ".codebeige")
    #expect(AppFolders.support.lastPathComponent == "Code Beige")
    #expect(AppFolders.logs.path.hasSuffix("Library/Logs/Code Beige"))
    #expect(AppFolders.samples.path.hasSuffix("Documents/Code Beige Samples"))
  }
}
