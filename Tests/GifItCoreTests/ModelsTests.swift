import Foundation
import GifItCore
import Testing

@Test func defaultSettingsMatchPrimaryWorkflow() {
  let settings = CaptureSettings()
  #expect(settings.format == .gif)
  #expect(settings.gifQuality == .standard)
  #expect(settings.destination == .clipboard)
  #expect(settings.includesCursor)
  #expect(settings.showsMouseClicks)
  #expect(settings[shortcutFor: .frontmostWindow].displayName == "⌃⌥G")
  #expect(settings[shortcutFor: .currentScreen].displayName == "⌃⌥⇧G")
}

@Test func gifQualityPresetsTradeSizeForDetail() {
  #expect(GIFQuality.allCases.map(\.displayName) == ["Low", "Medium", "High"])
  #expect(GIFQuality.allCases.map(\.framesPerSecond) == [10, 20, 30])
  #expect(GIFQuality.allCases.map(\.maximumPixelDimension) == [640, 1_280, 1_920])
  for quality in GIFQuality.allCases {
    let frameCount = Int(30 * quality.framesPerSecond)
    let duration = (0..<frameCount).reduce(0.0) { $0 + quality.frameDelay(at: $1) }
    #expect(abs(duration - 30) < 0.001)
  }
}

@Test func captureSettingsDecodeLegacyDataWithStandardGIFQuality() throws {
  let legacyJSON = #"""
    {
      "format": "gif",
      "destination": "clipboard",
      "includesCursor": true,
      "showsMouseClicks": true,
      "shortcut": {
        "keyCode": 5,
        "keyLabel": "G",
        "modifiers": 6
      }
    }
    """#

  let settings = try JSONDecoder().decode(
    CaptureSettings.self,
    from: Data(legacyJSON.utf8)
  )

  #expect(settings.gifQuality == .standard)
  #expect(settings.shortcut == .defaultShortcut)
  #expect(settings.screenShortcut == .defaultScreenShortcut)
}

@Test func legacyWindowShortcutTakesPriorityOverNewScreenDefault() throws {
  var settings = CaptureSettings()
  settings.shortcut = .defaultScreenShortcut
  settings.shortcut.keyLabel = "g"
  let data = try JSONEncoder().encode(settings)
  var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  legacy.removeValue(forKey: "screenShortcut")

  let migrated = try JSONDecoder().decode(
    CaptureSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
  #expect(migrated.shortcut == settings.shortcut)
  #expect(migrated.screenShortcut == .defaultShortcut)
}

@Test func shortcutAssignmentsAreIndependentAndMatchByPhysicalKeys() {
  var settings = CaptureSettings()
  let replacement = GlobalShortcut(keyCode: 8, keyLabel: "C", modifiers: [.command, .shift])
  settings[shortcutFor: .currentScreen] = replacement
  #expect(settings.mode(for: .defaultShortcut) == .frontmostWindow)
  #expect(settings.mode(for: .defaultScreenShortcut) == nil)
  #expect(settings.mode(for: replacement) == .currentScreen)
  var relabeled = replacement
  relabeled.keyLabel = "c"
  #expect(settings.mode(for: relabeled) == .currentScreen)
  settings[shortcutFor: .frontmostWindow] = .defaultScreenShortcut
  #expect(settings.mode(for: .defaultScreenShortcut) == .frontmostWindow)
  #expect(settings.screenShortcut == replacement)
}

@Test func artifactNamesAreStableAndAvoidCollisions() {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(secondsFromGMT: 0)!
  let date = calendar.date(
    from: DateComponents(
      year: 2026,
      month: 7,
      day: 14,
      hour: 15,
      minute: 42,
      second: 17
    ))!
  let directory = URL(fileURLWithPath: "/tmp")
  let occupied = Set(["Gif It 2026-07-14 at 15.42.17.gif"])

  let url = ArtifactNaming.uniqueURL(
    in: directory,
    format: .gif,
    date: date,
    calendar: calendar
  ) {
    occupied.contains($0)
  }

  #expect(url.lastPathComponent == "Gif It 2026-07-14 at 15.42.17 2.gif")
}
