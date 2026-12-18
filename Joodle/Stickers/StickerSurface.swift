import SwiftUI

struct StickerSurface: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    Canvas { context, size in
      for x in stride(from: 10.0, to: size.width, by: 20) {
        for y in stride(from: 10.0, to: size.height, by: 20) {
          context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)), with: .color(.primary.opacity(0.09)))
        }
      }
    }
    .background(LinearGradient(
      colors: dark
        ? [Color(red: 0.15, green: 0.21, blue: 0.29), .black, Color(red: 0.16, green: 0.22, blue: 0.28)]
        : [Color(red: 0.82, green: 0.88, blue: 0.94), Color(red: 0.66, green: 0.75, blue: 0.85),
           Color(red: 0.85, green: 0.89, blue: 0.92)],
      startPoint: .topLeading, endPoint: .bottomTrailing))
    .ignoresSafeArea()
  }
}

struct StickerHeader: View {
  let book: Bool
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Text(book ? "Sticker Book" : "Sticker Pack")
      .font(.headline)
      .accessibilityAddTraits(.isHeader)
      .lineLimit(1)
      .minimumScaleFactor(0.55)
      .padding(.horizontal, 52)
      .frame(maxWidth: .infinity, minHeight: 44)
      .overlay(alignment: .leading) {
        Button { dismiss() } label: {
          Image(systemName: book ? "chevron.backward" : "xmark")
            .font(.system(size: 19, weight: .medium))
            .frame(width: 44, height: 44)
            .background(.background.opacity(0.86), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(book ? "Done" : "Cancel")
        .keyboardShortcut(.cancelAction)
      }
  }
}
