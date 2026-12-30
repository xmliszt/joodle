//
//  VideoExporterTests.swift
//  JoodleTests
//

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
}
