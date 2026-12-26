//
//  MoodFacesView.swift
//  Joodle
//
//  Internal tool for drawing the five mood faces, previewing them and sharing
//  the strokes as JSON. Never visible in App Store builds.
//

import SwiftUI
import UniformTypeIdentifiers

struct MoodFacesView: View {
  private struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
  }

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var store = MoodFaceStore()
  @State private var editedMood: MoodFace?
  @State private var previewScheme: ColorScheme?
  @State private var wiggles = true
  @State private var exportFile: ExportFile?
  @State private var showsImporter = false
  @State private var importMessage: String?

  var body: some View {
    Form {
      facesSection
      previewSection
      fileSection
    }
    .onAppear { store.load() }
    .navigationTitle(Text(verbatim: "Mood Faces"))
    .navigationBarTitleDisplayMode(.inline)
    .fullScreenCover(item: $editedMood) { MoodFaceEditorView(mood: $0, store: store) }
    .sheet(item: $exportFile) { ShareSheet(items: [$0.url]) }
    .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.json], onCompletion: importFaces)
    .alert(
      Text(verbatim: "Import"),
      isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })
    ) {
      Button {} label: { Text(verbatim: "OK") }
    } message: {
      Text(verbatim: importMessage ?? "")
    }
  }

  private var facesSection: some View {
    Section {
      ForEach(MoodFace.allCases) { mood in
        Button { editedMood = mood } label: {
          HStack(spacing: 16) {
            face(mood, size: 56)
            Text(verbatim: mood.name)
              .foregroundStyle(Color.primary)
            Spacer()
            Text(verbatim: takesLabel(for: mood))
              .foregroundStyle(Color.secondary)
          }
          .contentShape(.rect)
        }
      }
    } header: {
      Text(verbatim: "Draw")
    } footer: {
      if let errorMessage = store.errorMessage ?? store.unreadableFileMessage {
        Text(verbatim: errorMessage).foregroundStyle(.red)
      } else {
        Text(verbatim: "Saved after every stroke, only on this iPhone.")
      }
    }
    .environment(\.allowsWiggleAnimation, false)
  }

  private var previewSection: some View {
    Section {
      Picker(selection: Binding(get: { previewScheme ?? colorScheme }, set: { previewScheme = $0 })) {
        Text(verbatim: "Light").tag(ColorScheme.light)
        Text(verbatim: "Dark").tag(ColorScheme.dark)
      } label: {
        Text(verbatim: "Background")
      }
      .pickerStyle(.segmented)

      Toggle(isOn: $wiggles) { Text(verbatim: "Wiggle") }
        .disabled(reduceMotion)

      VStack(alignment: .leading, spacing: 20) {
        previewRow("Calendar cell, 22 pt", size: 22)
        previewRow("Button, 36 pt", size: 36)
        previewRow("Row, 56 pt", size: 56)
        previewRow("Large, 160 pt", size: 160)
      }
      .padding(.vertical, 20)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.backgroundColor)
      .listRowInsets(EdgeInsets())
      .environment(\.colorScheme, previewScheme ?? colorScheme)
      .environment(\.forcesWiggleAnimation, true)
      .environment(\.allowsWiggleAnimation, wiggles && !reduceMotion)
    } header: {
      Text(verbatim: "Preview of the chosen takes")
    } footer: {
      if reduceMotion { Text(verbatim: "Reduce Motion is on, so the faces stay still.") }
    }
  }

  private var fileSection: some View {
    Section {
      Button {
        do { exportFile = ExportFile(url: try store.exportFile()) } catch {
          store.errorMessage = "Not exported: \(error.localizedDescription)"
        }
      } label: {
        Text(verbatim: "Export JSON")
      }
      .disabled(store.document.takes.isEmpty)
      Button { showsImporter = true } label: { Text(verbatim: "Import JSON") }
    } footer: {
      Text(verbatim: "The export holds every take. An import adds takes and never replaces one.")
    }
  }

  private func previewRow(_ title: String, size: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(verbatim: title)
        .font(.appCaption())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
      ScrollView(.horizontal) {
        HStack(spacing: 12) {
          ForEach(MoodFace.allCases) { face($0, size: size) }
        }
        .padding(.horizontal, 16)
      }
      .scrollIndicators(.hidden)
    }
  }

  @ViewBuilder
  private func face(_ mood: MoodFace, size: CGFloat) -> some View {
    if let take = store.document.chosenTake(for: mood) {
      MoodFaceImage(take: take, size: size)
    } else {
      Circle()
        .stroke(mood.color.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        .padding(1)
        .frame(width: size, height: size)
    }
  }

  private func takesLabel(for mood: MoodFace) -> String {
    let count = store.document.takes(for: mood).count
    return count == 1 ? "1 take" : "\(count) takes"
  }

  private func importFaces(_ result: Result<URL, Error>) {
    do {
      let counts = try store.importFile(at: result.get())
      importMessage = "\(counts.added) added, \(counts.identical) already here with identical strokes."
    } catch {
      importMessage = error.localizedDescription
    }
  }
}
