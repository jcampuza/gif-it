import Foundation
import GifItCore
import GifItMac
@preconcurrency import ScreenCaptureKit

@MainActor
protocol RecordingControlling: AnyObject {
  var onUnexpectedFinish: ((Result<URL, Error>) -> Void)? { get set }

  func start(
    filter: SCContentFilter,
    outputURL: URL,
    options: RecordingOptions,
    configureStream: (SCStream) -> Void
  ) async throws

  func stop() async throws -> URL
  func cancel() async
}

extension ScreenCaptureRecorder: RecordingControlling {}

protocol ArtifactStoring: Actor {
  func latestRecording() throws -> URL?
  func makeWorkingURL() throws -> URL
  func makeFinalURL(for format: CaptureFormat, date: Date) throws -> URL
  func promoteMP4(_ source: URL, date: Date) throws -> URL
  func remove(_ url: URL)
  func prune(now: Date, maximumAge: TimeInterval, limit: Int, preserving: Set<URL>) throws
}

extension ArtifactStoring {
  func makeFinalURL(for format: CaptureFormat) throws -> URL {
    try makeFinalURL(for: format, date: Date())
  }

  func promoteMP4(_ source: URL) throws -> URL {
    try promoteMP4(source, date: Date())
  }

  func prune(preserving: Set<URL> = []) throws {
    try prune(now: Date(), maximumAge: 86_400, limit: 10, preserving: preserving)
  }
}

extension ArtifactStore: ArtifactStoring {}

protocol MediaExporting: Actor {
  func makeGIF(
    from source: URL,
    to destinationURL: URL,
    quality: GIFQuality,
    progress: @escaping @Sendable (Double) -> Void
  ) async throws -> URL
}

extension MediaExporter: MediaExporting {}

@MainActor
protocol ArtifactDelivering: AnyObject {
  func deliver(
    artifact: URL,
    format: CaptureFormat,
    settings: CaptureSettings
  ) throws -> URL

  func copyToClipboard(artifact: URL, format: CaptureFormat) throws
}

extension ArtifactDelivery: ArtifactDelivering {}
