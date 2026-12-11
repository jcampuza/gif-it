@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import GifItCore
import ImageIO
import Testing

@testable import GifItMac

@Test func mediaExporterProducesAnimatedGIF() async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let source = root.appendingPathComponent("fixture.mp4")
  let destination = root.appendingPathComponent("fixture.gif")
  try await makeFixtureVideo(at: source)

  let exporter = MediaExporter()
  _ = try await exporter.makeGIF(from: source, to: destination) { _ in }

  let imageSource = try #require(CGImageSourceCreateWithURL(destination as CFURL, nil))
  #expect(CGImageSourceGetCount(imageSource) >= 2)
  for url in [source, destination] {
    let poster = try await RecordingThumbnail.image(for: url)
    #expect(poster.width > 0 && poster.width <= 480)
    #expect(poster.height > 0 && poster.height <= 480)
    #expect(abs(Double(poster.width) / Double(poster.height) - 16.0 / 9.0) < 0.02)
  }
  let properties = CGImageSourceCopyProperties(imageSource, nil) as? [CFString: Any]
  let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
  #expect(gif?[kCGImagePropertyGIFLoopCount] as? Int == 0)
}

@Test func mediaExporterAppliesGIFQualityFrameRate() async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let source = root.appendingPathComponent("fixture.mp4")
  try await makeFixtureVideo(at: source)
  let duration = try await AVURLAsset(url: source).load(.duration).seconds
  let exporter = MediaExporter()
  for quality in GIFQuality.allCases {
    let destination = root.appendingPathComponent("\(quality.rawValue).gif")
    _ = try await exporter.makeGIF(from: source, to: destination, quality: quality) { _ in }
    let gif = try #require(CGImageSourceCreateWithURL(destination as CFURL, nil))
    let count = CGImageSourceGetCount(gif)
    #expect(count == Int(ceil(duration * quality.framesPerSecond)))
    var playbackTime = 0.0
    for index in 0..<count {
      let frame = CGImageSourceCopyPropertiesAtIndex(gif, index, nil) as? [CFString: Any]
      let metadata = frame?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
      let delay = try #require(metadata?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
      playbackTime += delay
    }
    #expect(abs(playbackTime - Double(count) / quality.framesPerSecond) <= 0.0051)
    if quality == .high {
      // The fixture is 15 fps, so the first frame should hold for two 30 fps ticks.
      func pixels(_ index: Int) throws -> Data {
        let image = try #require(CGImageSourceCreateImageAtIndex(gif, index, nil))
        return try #require(image.dataProvider?.data) as Data
      }
      let first = try pixels(0)
      let second = try pixels(1)
      let third = try pixels(2)
      #expect(first == second)
      #expect(second != third)
    }
  }
}

private func makeFixtureVideo(at url: URL) async throws {
  let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
  let input = AVAssetWriterInput(
    mediaType: .video,
    outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: 160,
      AVVideoHeightKey: 90,
    ]
  )
  input.expectsMediaDataInRealTime = false
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(
    assetWriterInput: input,
    sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: 160,
      kCVPixelBufferHeightKey as String: 90,
    ]
  )
  writer.add(input)
  #expect(writer.startWriting())
  writer.startSession(atSourceTime: .zero)

  for index in 0..<6 {
    while !input.isReadyForMoreMediaData {
      try await Task.sleep(for: .milliseconds(10))
    }
    let pixelBuffer = try makePixelBuffer(value: UInt8(index * 35))
    #expect(
      adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(index), timescale: 15)))
  }
  input.markAsFinished()
  await writer.finishWriting()
  #expect(writer.status == .completed)
}

private func makePixelBuffer(value: UInt8) throws -> CVPixelBuffer {
  var optionalBuffer: CVPixelBuffer?
  let status = CVPixelBufferCreate(
    kCFAllocatorDefault,
    160,
    90,
    kCVPixelFormatType_32BGRA,
    [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
    &optionalBuffer
  )
  guard status == kCVReturnSuccess, let buffer = optionalBuffer else {
    throw CocoaError(.fileWriteUnknown)
  }
  CVPixelBufferLockBaseAddress(buffer, [])
  if let base = CVPixelBufferGetBaseAddress(buffer) {
    memset(base, Int32(value), CVPixelBufferGetDataSize(buffer))
  }
  CVPixelBufferUnlockBaseAddress(buffer, [])
  return buffer
}
