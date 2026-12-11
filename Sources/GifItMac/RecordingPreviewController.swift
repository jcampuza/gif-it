import AVFoundation
import AppKit
import ImageIO
import Quartz

enum RecordingThumbnail {
  /// Decode a bounded poster frame off the main actor, even for a large animated GIF.
  @concurrent
  static func image(for url: URL) async throws -> CGImage {
    let limit = 480
    if url.pathExtension.lowercased() == "gif" {
      let options =
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: limit,
        ] as CFDictionary
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
      else { throw CocoaError(.fileReadCorruptFile) }
      return image
    }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: limit, height: limit)
    return try await generator.image(at: .zero).image
  }
}

@MainActor
public final class RecordingPreviewController {
  private var preview: NSPanel?
  private var thumbnail: NSPanel?
  private var loading: Task<Void, Never>?
  private var dismissal: Task<Void, Never>?

  public init() {}

  public func showThumbnail(for url: URL, on screen: NSScreen?) {
    dismiss()
    loading = Task { [weak self] in
      let image = try? await RecordingThumbnail.image(for: url)
      guard !Task.isCancelled, let self else { return }
      let poster =
        image.map { NSImage(cgImage: $0, size: .zero) }
        ?? NSWorkspace.shared.icon(forFile: url.path)
      self.presentThumbnail(poster, url: url, screen: screen)
    }
  }

  public func showPreview(for url: URL, on screen: NSScreen? = nil) {
    dismiss()
    let screen = screen ?? CaptureTarget.screenUnderPointer() ?? NSScreen.main
    guard let visible = screen?.visibleFrame else { return }
    let frame = NSRect(
      origin: .zero,
      size: NSSize(width: min(960, visible.width * 0.8), height: min(640, visible.height * 0.8))
    )
    guard let view = QLPreviewView(frame: frame, style: .normal) else { return }
    let window = NSPanel(
      contentRect: frame, styleMask: [.titled, .closable, .resizable],
      backing: .buffered, defer: false
    )
    window.title = url.lastPathComponent
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.contentView = view
    window.setFrameOrigin(
      NSPoint(x: visible.midX - window.frame.midX, y: visible.midY - window.frame.midY))
    view.autostarts = true
    view.previewItem = url as NSURL
    preview = window
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  public func dismiss() {
    loading?.cancel()
    loading = nil
    dismissal?.cancel()
    dismissal = nil
    thumbnail?.orderOut(nil)
    thumbnail = nil
    preview?.close()
    preview = nil
  }

  private func presentThumbnail(_ image: NSImage, url: URL, screen: NSScreen?) {
    guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
    let scale = min(220 / image.size.width, 150 / image.size.height)
    let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
    let view = ThumbnailView(frame: NSRect(origin: .zero, size: size))
    view.image = image
    view.imageScaling = .scaleProportionallyUpOrDown
    view.wantsLayer = true
    view.layer?.cornerRadius = 10
    view.layer?.masksToBounds = true
    view.layer?.borderWidth = 3
    view.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
    view.toolTip = "Click to preview or drag the recording into another app"
    view.setAccessibilityLabel("Preview last recording")
    view.url = url
    view.open = { [weak self] in self?.showPreview(for: url, on: screen) }
    view.hold = { [weak self] hold in self?.setHeld(hold) }
    view.didCopy = { [weak self] in self?.dismiss() }
    let panel = NSPanel.captureOverlay(content: view)
    panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 20, y: visible.minY + 20))
    thumbnail = panel
    panel.orderFrontRegardless()
    setHeld(false)
  }

  private func setHeld(_ held: Bool) {
    dismissal?.cancel()
    guard !held else { return }
    dismissal = Task { [weak self] in
      try? await Task.sleep(for: .seconds(6))
      guard !Task.isCancelled else { return }
      self?.dismiss()
    }
  }
}

private final class ThumbnailView: NSImageView, NSDraggingSource {
  var url: URL?
  var open: (() -> Void)?
  var hold: ((Bool) -> Void)?
  var didCopy: (() -> Void)?
  private var pressedAt: NSPoint?
  private var dragging = false

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil else { return }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
        owner: self, userInfo: nil))
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseEntered(with event: NSEvent) { hold?(true) }

  override func mouseExited(with event: NSEvent) {
    if !dragging && pressedAt == nil { hold?(false) }
  }

  override func mouseDown(with event: NSEvent) {
    pressedAt = event.locationInWindow
    hold?(true)
  }

  override func mouseUp(with event: NSEvent) {
    guard pressedAt != nil else { return }
    pressedAt = nil
    if bounds.contains(convert(event.locationInWindow, from: nil)) {
      open?()
    } else {
      hold?(false)
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let start = pressedAt, let url, let image else { return }
    let point = event.locationInWindow
    guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
    pressedAt = nil
    dragging = true
    let item = NSDraggingItem(pasteboardWriter: url as NSURL)
    item.setDraggingFrame(bounds, contents: image)
    beginDraggingSession(with: [item], event: event, source: self)
  }

  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    .copy
  }

  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    dragging = false
    if operation.isEmpty {
      hold?(false)
    } else {
      didCopy?()
    }
  }
}
