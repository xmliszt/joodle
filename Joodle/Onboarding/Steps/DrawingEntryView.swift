import SwiftUI

struct DrawingEntryView: View {
  @ObservedObject var viewModel: OnboardingViewModel
  @Environment(\.layoutSpec) private var layoutSpec

  private let horizontalPadding: CGFloat = 24

  var body: some View {
    GeometryReader { geometry in
      let side = layoutSpec.onboardingCanvasSide(in: geometry.size, horizontalPadding: horizontalPadding)
      VStack(spacing: 0) {
        Spacer(minLength: 0)
        VStack(alignment: .leading, spacing: 16) {
          ViewThatFits(in: .vertical) {
            intro.fixedSize(horizontal: false, vertical: true)
            ScrollView { intro }
          }

          OnboardingDrawingCanvas(
            drawingData: $viewModel.firstJoodleData,
            placeholderData: PLACEHOLDER_DATA,
            displaySide: side
          )
          .padding(.vertical)
          .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: layoutSpec.canvasDisplayMaxSide > CANVAS_SIZE ? max(side, CANVAS_SIZE) : .infinity)
        .padding(.horizontal, horizontalPadding)
        Spacer(minLength: 0)

        OnboardingButtonView(
          label: "Capture this moment",
          onClick: { viewModel.completeStep(.drawingEntry) },
          disabled: viewModel.firstJoodleData?.isEmpty ?? true)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .navigationBarHidden(true)
  }

  private var intro: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Rough day? Great day?")
        .font(.appTitle())
        .fontWeight(.semibold)
        .foregroundColor(.secondary)
      Text("Capture a moment of your day on the canvas below.")
        .font(.appTitle3())
        .foregroundColor(.primary)
        .fontWeight(.semibold)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

#Preview {
  DrawingEntryView(viewModel: OnboardingViewModel())
}
