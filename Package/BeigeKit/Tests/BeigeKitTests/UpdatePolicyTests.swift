import BeigeKit
import Testing

struct UpdatePolicyTests {
  @Test func aCleanReleaseBuildChecksTheServicesFeed() {
    let policy = UpdatePolicy(isDebugBuild: false, gitCommitSHA: "893caac2f", feedOverride: nil)
    #expect(policy.isEnabled)
    #expect(policy.feedURLString == "https://codebeige.mathieutozer.com/appcast.xml")
  }

  @Test func debugDirtyAndUnidentifiedBuildsNeverUpdate() {
    #expect(!UpdatePolicy(isDebugBuild: true, gitCommitSHA: "893caac2f", feedOverride: nil).isEnabled)
    #expect(!UpdatePolicy(isDebugBuild: false, gitCommitSHA: "893caac2f-dirty", feedOverride: nil).isEnabled)
    #expect(!UpdatePolicy(isDebugBuild: false, gitCommitSHA: "unknown", feedOverride: nil).isEnabled)
    #expect(!UpdatePolicy(isDebugBuild: false, gitCommitSHA: "", feedOverride: nil).isEnabled)
    #expect(!UpdatePolicy(isDebugBuild: false, gitCommitSHA: nil, feedOverride: nil).isEnabled)
  }

  @Test func aFeedOverrideEnablesAnyBuildAndReplacesTheFeed() {
    let policy = UpdatePolicy(
      isDebugBuild: true, gitCommitSHA: "893caac2f-dirty", feedOverride: " http://127.0.0.1:8080/appcast.xml ")
    #expect(policy.isEnabled)
    #expect(policy.feedURLString == "http://127.0.0.1:8080/appcast.xml")
  }

  @Test func anOverrideThatIsntAWebURLIsIgnored() {
    for bad in ["", "   ", "file:///tmp/appcast.xml", "not a url", "https://"] {
      let policy = UpdatePolicy(isDebugBuild: true, gitCommitSHA: "893caac2f", feedOverride: bad)
      #expect(!policy.isEnabled, "\(bad)")
      #expect(policy.feedURLString == "https://codebeige.mathieutozer.com/appcast.xml")
    }
  }
}

struct UpdateChannelTests {
  @Test func everyoneGetsStableAndOnlyThoseWhoAskGetBetas() {
    let stable = UpdatePolicy(isDebugBuild: false, gitCommitSHA: "893caac2f", feedOverride: nil)
    #expect(stable.allowedChannels.isEmpty)
    let beta = UpdatePolicy(isDebugBuild: false, gitCommitSHA: "893caac2f", feedOverride: nil, wantsBetas: true)
    #expect(beta.allowedChannels == ["beta"])
    #expect(beta.feedURLString == stable.feedURLString)
  }
}
