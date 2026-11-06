@testable import BeigeKit
import Testing

struct AppleShareConfigTests {
  @Test func volumesComeFromEverySectionButGlobalAndHomes() {
    let config = """
      ;
      ; Netatalk 3.x configuration for Classic Mac compatibility
      ;
      [Global]
        afp listen = 0.0.0.0:548
        ea = sys
      [Homes]
        basedir regex = /home
      [Builds]
        path = /shares/builds
        guest ok = yes
      ; [Old]
      ;   path = /shares/old
      [Code Beige]
        guest ok = yes
        path=/shares/codebeige
      """
    let volumes = AppleShareServer.afpVolumes(config)
    #expect(volumes.map(\.name) == ["Builds", "Code Beige"])
    #expect(volumes.map(\.path) == ["/shares/builds", "/shares/codebeige"])
  }

  @Test func theAppsOwnConfigSharesItsVolume() {
    let volumes = AppleShareServer.afpVolumes(AppleShareServer.afpConfig(volumeName: "Code Beige"))
    #expect(volumes.map(\.name) == ["Code Beige"])
    #expect(volumes.map(\.path) == ["/shares/codebeige"])
  }
}
