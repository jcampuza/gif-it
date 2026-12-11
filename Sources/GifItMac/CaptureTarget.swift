import AppKit
import GifItCore
@preconcurrency import ScreenCaptureKit

public enum ScreenSelectionError: LocalizedError {
  case unavailable

  public var errorDescription: String? {
    "The screen under the pointer is unavailable. Move the pointer to a screen and try again."
  }
}

/// Everything the shared recorder needs from target selection.
@MainActor
public struct CaptureTarget {
  public let filter: SCContentFilter
  public let panelScreen: NSScreen?
  public let showsPanel: Bool

  public init(window filter: SCContentFilter) {
    self.filter = filter
    panelScreen = nil
    showsPanel = true
  }

  /// Snapshot before requesting permission or awaiting ScreenCaptureKit. The focused
  /// window's screen can differ from the screen under the pointer.
  public static func screenUnderPointer() -> NSScreen? {
    CurrentScreenPolicy.select(from: NSScreen.screens, at: NSEvent.mouseLocation, frame: \.frame)
  }

  public init(screen: NSScreen?) async throws {
    guard let screen,
      let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
        as? CGDirectDisplayID
    else { throw ScreenSelectionError.unavailable }

    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: false
    )
    guard let display = content.displays.first(where: { $0.displayID == id }) else {
      throw ScreenSelectionError.unavailable
    }

    // Excluding the process also excludes the Stop panel created after the stream starts.
    let ownApps = content.applications.filter {
      $0.processID == ProcessInfo.processInfo.processIdentifier
    }
    filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
    panelScreen = screen
    showsPanel = !ownApps.isEmpty
  }
}
