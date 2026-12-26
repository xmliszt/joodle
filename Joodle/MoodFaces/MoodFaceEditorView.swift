//
//  MoodFaceEditorView.swift
//  Joodle
//
//  Draws the takes of one mood on the app's drawing canvas.
//

import SwiftUI

struct MoodFaceEditorView: View {
  let mood: MoodFace
  let store: MoodFaceStore

  private struct Drawing {
    var paths: [Path] = []
    var metadata: [PathMetadata] = []

    var strokes: [PathData] {
      zip(paths, metadata).map { path, metadata in
        PathData(points: path.strokePoints(isDot: metadata.isDot), isDot: metadata.isDot)
      }
    }
  }

  private static let guideDiameter: CGFloat = 290

  @Environment(\.dismiss) private var dismiss
  @AppStorage("moodFaces.showsGuide") private var showsGuide = true

  @State private var takeID = UUID()
  /// The take that was opened, if any. Its first edit goes to a copy, so the
  /// opened take is kept.
  @State private var opened: (id: UUID, paths: [Path])?
  /// Changes with every opened or new take, to give each a fresh canvas.
  @State private var canvasID = UUID()
  @State private var drawing = Drawing()
  /// Paths as last loaded or saved, so opening a take does not rewrite it.
  @State private var savedPaths: [Path] = []
  @State private var currentPath = Path()
  @State private var currentPathIsDot = false
  @State private var isDrawing = false
  @State private var isEraserActive = false
  @State private var undoStack: [Drawing] = []
  @State private var redoStack: [Drawing] = []
  @State private var showsTrashOptions = false

  private var takes: [MoodFaceTake] { store.document.takes(for: mood) }
  private var currentTake: MoodFaceTake? { takes.first { $0.id == takeID } }

  var body: some View {
    NavigationStack {
      VStack(spacing: 20) {
        canvas
        takesStrip
        chooseButton
        Toggle(isOn: $showsGuide) { Text(verbatim: "Circle guide (never exported)") }
          .frame(width: CANVAS_SIZE)
        if let errorMessage = store.errorMessage {
          Text(verbatim: errorMessage)
            .font(.appCaption())
            .foregroundStyle(.red)
        }
        Spacer(minLength: 0)
      }
      .padding(.top, 8)
      .navigationTitle(Text(verbatim: mood.name))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button { dismiss() } label: { Text(verbatim: "Done") }
        }
      }
    }
    .onAppear {
      if let take = store.document.chosenTake(for: mood) { open(take) }
    }
    .onDisappear(perform: tidyTakes)
    .onChange(of: drawing.paths) { _, paths in
      guard paths != savedPaths else { return }
      savedPaths = paths
      let openedID = opened?.id
      let editedID = takeID == openedID ? UUID() : takeID
      store.update {
        if let openedID, takeID == openedID { $0.copyTake(id: openedID, as: editedID) }
        $0.setStrokes(drawing.strokes, id: editedID, mood: mood)
      }
      takeID = editedID
      if paths.isEmpty { isEraserActive = false }
    }
    .confirmationDialog(
      Text(verbatim: "Clear the canvas?"), isPresented: $showsTrashOptions, titleVisibility: .visible
    ) {
      Button { startNewTake() } label: { Text(verbatim: "Keep This Take and Start a New One") }
      Button(role: .destructive, action: deleteTake) { Text(verbatim: "Delete This Take") }
      Button(role: .cancel) {} label: { Text(verbatim: "Cancel") }
    }
  }

  private var canvas: some View {
    SharedCanvasView(
      paths: $drawing.paths,
      pathMetadata: $drawing.metadata,
      currentPath: $currentPath,
      currentPathIsDot: $currentPathIsDot,
      isDrawing: $isDrawing,
      buttonsConfig: CanvasButtonsConfig(
        onClear: { showsTrashOptions = true },
        onUndo: undo,
        onRedo: redo,
        canClear: !drawing.paths.isEmpty,
        canUndo: !undoStack.isEmpty,
        canRedo: !redoStack.isEmpty,
        isEraserActive: isEraserActive,
        onToggleEraser: {
          Haptic.play(with: .light)
          isEraserActive.toggle()
        },
        onEraseBegan: saveUndoState
      ),
      strokeColor: mood.color,
      onCommitStroke: commitStroke
    ) {
      Button(action: startNewTake) { Image(systemName: "plus") }
        .circularGlassButton()
        .disabled(drawing.paths.isEmpty)
        .accessibilityLabel(Text(verbatim: "New take"))
    }
    .id(canvasID)
    .overlay(alignment: .bottom) {
      if showsGuide {
        Circle()
          .stroke(.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
          .frame(width: Self.guideDiameter, height: Self.guideDiameter)
          .frame(width: CANVAS_SIZE, height: CANVAS_SIZE)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .frame(width: CANVAS_SIZE)
  }

  private var takesStrip: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 10) {
        ForEach(Array(takes.enumerated()), id: \.element.id) { index, take in
          Button { open(take) } label: {
            MoodFaceImage(take: take, size: 60)
              .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
              .overlay {
                RoundedRectangle(cornerRadius: 12)
                  .strokeBorder(take.id == takeID ? mood.color : .clear, lineWidth: 2)
              }
              .overlay(alignment: .topTrailing) {
                if take.isChosen {
                  Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.white, mood.color)
                    .padding(3)
                }
              }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text(verbatim: "Take \(index + 1)\(take.isChosen ? ", chosen" : "")"))
        }
      }
      .padding(.horizontal, 24)
    }
    .scrollIndicators(.hidden)
    .environment(\.allowsWiggleAnimation, false)
    .frame(height: 60)
  }

  private var chooseButton: some View {
    Button {
      if let currentTake { store.update { $0.choose(currentTake) } }
    } label: {
      Text(verbatim: currentTake?.isChosen == true ? "This is the chosen take" : "Use this take")
    }
    .buttonStyle(.bordered)
    .disabled(currentTake?.isChosen != false)
  }

  private func open(_ take: MoodFaceTake) {
    guard take.id != takeID else { return }
    resetSession()
    takeID = take.id
    drawing = Drawing(
      paths: take.strokes.map { $0.makePath() },
      metadata: take.strokes.map { PathMetadata(isDot: $0.isDot || $0.points.count == 1) })
    savedPaths = drawing.paths
    opened = (take.id, drawing.paths)
  }

  private func startNewTake() {
    resetSession()
    takeID = UUID()
    opened = nil
    drawing = Drawing()
    savedPaths = []
  }

  private func deleteTake() {
    store.update {
      if let opened, opened.id != takeID {
        $0.removeCopy(id: takeID, of: opened.id)
      } else {
        $0.remove(id: takeID)
      }
    }
    startNewTake()
    if let take = store.document.chosenTake(for: mood) { open(take) }
  }

  /// Drop a copy that ended up empty or back at the opened strokes, and any
  /// other empty take.
  private func tidyTakes() {
    store.update {
      if let opened, opened.id != takeID, drawing.paths.isEmpty || drawing.paths == opened.paths {
        $0.removeCopy(id: takeID, of: opened.id)
      }
      $0.removeEmptyTakes()
    }
  }

  private func resetSession() {
    tidyTakes()
    canvasID = UUID()
    undoStack = []
    redoStack = []
    currentPath = Path()
    currentPathIsDot = false
    isDrawing = false
    isEraserActive = false
  }

  private func commitStroke() {
    guard !currentPath.isEmpty else { return }
    saveUndoState()
    drawing.metadata.append(PathMetadata(isDot: currentPathIsDot))
    drawing.paths.append(currentPath)
    currentPath = Path()
    currentPathIsDot = false
    isDrawing = false
  }

  private func saveUndoState() {
    undoStack.append(drawing)
    redoStack = []
  }

  private func undo() {
    guard let previous = undoStack.popLast() else { return }
    redoStack.append(drawing)
    drawing = previous
  }

  private func redo() {
    guard let next = redoStack.popLast() else { return }
    undoStack.append(drawing)
    drawing = next
  }
}

/// One take drawn by the app's doodle renderer in its mood color.
struct MoodFaceImage: View {
  let take: MoodFaceTake
  let size: CGFloat

  var body: some View {
    DrawingDisplayView(
      entry: nil, doodle: take.doodle, displaySize: size, skipAppearAnimation: true, tint: take.mood.color)
  }
}
