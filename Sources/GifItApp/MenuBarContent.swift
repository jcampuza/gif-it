import AppKit
import GifItCore
import SwiftUI

struct MenuBarContent: View {
  @ObservedObject var model: AppModel
  let requestQuit: () -> Void
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    ForEach(CaptureMode.allCases, id: \.self) { mode in
      let shortcut = model.settings[shortcutFor: mode]
      let title = "Capture \(mode.title)"
      if let key = shortcut.menuKeyEquivalent {
        Button(title) { model.requestCapture(mode) }
          .keyboardShortcut(key, modifiers: shortcut.menuEventModifiers)
          .disabled(!model.canCapture)
      } else {
        Button("\(title)  \(shortcut.displayName)") { model.requestCapture(mode) }
          .disabled(!model.canCapture)
      }
    }

    Button("Choose Window to Capture…") {
      model.requestCaptureWithPicker()
    }
    .disabled(!model.canCapture)

    Button("Stop Recording") {
      Task { await model.stopRecording() }
    }
    .disabled(!model.canStop)

    Divider()

    if case .converting(let progress) = model.phase {
      Text("Converting GIF… \(Int(progress * 100))%")
    } else {
      Text(model.statusMessage)
    }

    Button("Preview Last Recording") {
      model.previewLastRecording()
    }
    .disabled(!model.hasLastArtifact || !model.canCapture)

    Button("Re-copy Last Recording to Clipboard") {
      model.recopyLastRecording()
    }
    .disabled(!model.hasLastArtifact)

    Button("Save Last Recording As…") {
      model.saveLastRecordingAs()
    }
    .disabled(!model.hasLastArtifact)

    Divider()

    Button("Settings…") {
      NSApp.activate(ignoringOtherApps: true)
      openSettings()
    }
    .keyboardShortcut(",")

    Button("Quit Gif It") {
      requestQuit()
    }
    .keyboardShortcut("q")
  }
}

extension CaptureMode {
  var title: String {
    switch self {
    case .frontmostWindow: "Frontmost Window"
    case .currentScreen: "Current Screen"
    }
  }
}

extension GlobalShortcut {
  fileprivate var menuKeyEquivalent: KeyEquivalent? {
    switch keyLabel {
    case "↩": .return
    case "⇥": .tab
    case "Space": .space
    case "⌫": .delete
    case "←": .leftArrow
    case "→": .rightArrow
    case "↓": .downArrow
    case "↑": .upArrow
    default:
      keyLabel.count == 1
        ? keyLabel.lowercased().first.map { KeyEquivalent($0) }
        : nil
    }
  }

  fileprivate var menuEventModifiers: EventModifiers {
    var value: EventModifiers = []
    if modifiers.contains(.command) { value.insert(.command) }
    if modifiers.contains(.option) { value.insert(.option) }
    if modifiers.contains(.control) { value.insert(.control) }
    if modifiers.contains(.shift) { value.insert(.shift) }
    return value
  }
}
