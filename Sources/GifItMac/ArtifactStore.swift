import Foundation
import GifItCore

public actor ArtifactStore {
  public let rootURL: URL
  private let fileManager: FileManager

  public init(
    rootURL: URL? = nil,
    fileManager: FileManager = .default
  ) {
    self.fileManager = fileManager
    if let rootURL {
      self.rootURL = rootURL
    } else {
      let cache = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      let bundleID = Bundle.main.bundleIdentifier ?? "com.josephcampuzano.gif-it"
      self.rootURL =
        cache
        .appendingPathComponent(bundleID, isDirectory: true)
        .appendingPathComponent("Captures", isDirectory: true)
    }
  }

  public func makeWorkingURL() throws -> URL {
    try ensureRoot()
    return rootURL.appendingPathComponent("Working-\(UUID().uuidString).mp4")
  }

  public func makeFinalURL(for format: CaptureFormat, date: Date = Date()) throws -> URL {
    try ensureRoot()
    return ArtifactNaming.uniqueURL(in: rootURL, format: format, date: date) { name in
      fileManager.fileExists(atPath: rootURL.appendingPathComponent(name).path)
    }
  }

  public func promoteMP4(_ source: URL, date: Date = Date()) throws -> URL {
    let destination = try makeFinalURL(for: .mp4, date: date)
    try fileManager.moveItem(at: source, to: destination)
    return destination
  }

  public func remove(_ url: URL) {
    try? fileManager.removeItem(at: url)
  }

  /// Removes stale captures. URLs in `preserving` are kept regardless of age or position so
  /// the most recent recording stays available for re-copying long after it was delivered.
  public func prune(
    now: Date = Date(),
    maximumAge: TimeInterval = 86_400,
    limit: Int = 10,
    preserving: Set<URL> = []
  ) throws {
    let kept = Set(preserving.map(\.standardizedFileURL))
    let files = try cachedFiles().filter { !kept.contains($0.url.standardizedFileURL) }
    for (index, entry) in files.enumerated() {
      if index >= limit || now.timeIntervalSince(entry.modified) > maximumAge {
        try? fileManager.removeItem(at: entry.url)
      }
    }
  }

  /// Only finished, named exports can be reopened after a relaunch.
  public func latestRecording() throws -> URL? {
    try cachedFiles().first { entry in
      entry.size > 0 && entry.url.lastPathComponent.hasPrefix("Gif It ")
        && CaptureFormat(rawValue: entry.url.pathExtension.lowercased()) != nil
    }?.url
  }

  private typealias CachedFile = (url: URL, modified: Date, size: Int)

  private func cachedFiles() throws -> [CachedFile] {
    try ensureRoot()
    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
    let entries = try fileManager.contentsOfDirectory(
      at: rootURL,
      includingPropertiesForKeys: Array(keys),
      options: [.skipsHiddenFiles]
    )
    return entries.compactMap { url -> CachedFile? in
      guard let values = try? url.resourceValues(forKeys: keys),
        values.isRegularFile == true
      else { return nil }
      // Use the same root as makeFinalURL even when the directory is a symlink.
      let file = rootURL.appendingPathComponent(url.lastPathComponent)
      return (file, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
    }
    .sorted { $0.modified > $1.modified }
  }

  private func ensureRoot() throws {
    try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
  }
}
