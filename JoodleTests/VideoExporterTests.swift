//
//  VideoExporterTests.swift
//  JoodleTests
//

import AVFoundation
import Testing
import UIKit

@testable import Joodle

struct VideoExporterTests {
  @MainActor @Test func theExporterLetsGoOfEachFrameBeforeItAsksForTheNext() async throws {
    weak var previous: UIImage?
    var held = 0
    let size = CGSize(width: 64, height: 64)
    let url = try await VideoExporter().createVideo(frameCount: 12, size: size, frameRate: 30) { _ in
      if previous != nil { held += 1 }
      let image = autoreleasepool { UIGraphicsImageRenderer(size: size).image { _ in } }
      previous = image
      return image
    }
    try FileManager.default.removeItem(at: url)
    #expect(held == 0)
  }

  @Test(.timeLimit(.minutes(1))) func anExportEndsWithAnErrorWhenItsWriterHasStopped() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
    ])
    writer.add(input)
    #expect(writer.startWriting())
    writer.cancelWriting()
    await #expect(throws: VideoExporter.ExportError.self) {
      try await VideoExporter.waitUntilReady(input, of: writer)
    }
  }
}
