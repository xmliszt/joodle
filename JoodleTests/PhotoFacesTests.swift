import SwiftUI
import Testing

@testable import Joodle

struct PhotoFacesTests {
  private func input(x: CGFloat?) -> PhotoFaces.Input {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100)).image { renderer in
      UIColor.white.setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
      UIColor.black.setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 30, height: 100))
    }
    let lines = x.map { [Path(ellipseIn: CGRect(x: $0 - 2.5, y: 90, width: 5, height: 5))] } ?? []
    return .init(
      image: image, position: .init(zoom: 1, rotation: .zero, offset: .zero),
      lines: lines, dots: lines.map { _ in true }, paper: .black, accent: .red, scale: 1)
  }

  @Test func choosesInkUnderTheDrawingOrAcrossThePhotoWhenEmpty() throws {
    #expect(try #require(input(x: nil).render()).ink == .black)
    #expect(try #require(input(x: 20).render()).ink == .white)
    #expect(try #require(input(x: 300).render()).ink == .black)
    var rotated = input(x: 300)
    rotated = .init(
      image: rotated.image, position: .init(zoom: 1, rotation: .degrees(180), offset: .zero),
      lines: rotated.lines, dots: rotated.dots, paper: .black, accent: .red, scale: 1)
    #expect(try #require(rotated.render()).ink == .white)
  }
}
