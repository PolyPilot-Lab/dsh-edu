import Foundation
import Testing

struct RunnerTests {
  @Test func desktopBundle() {
    #expect(Bundle.main.bundleIdentifier == "local.dshgo.desktop")
  }
}
