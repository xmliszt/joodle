//
//  AfterDoodlePopupView.swift
//  Joodle
//

import SwiftUI

/// The popup after a day's first doodle: the film strip that sets the mood, the
/// note editor, or the strip above the editor. Nothing is saved until Save.
struct AfterDoodlePopupView: View {
  let prompt: AfterDoodlePrompt
  /// The doodle the user just drew.
  let doodle: Doodle?
  /// Saves the answers, and returns `false` if the mood could not be saved.
  let onSave: (_ mood: Mood?, _ note: String) -> Bool
  let onDismiss: () -> Void
  let onNavigateToSettings: () -> Void

  @State private var reel = FilmReel(mood: nil)
  @State private var noteText: String = ""
  @State private var isAnimating: Bool = false
  @State private var isTextFieldFocused: Bool = false
  @State private var saveFailed = false
  @Environment(\.layoutContext) private var layoutContext

  /// If `true`, the screen is wide: the doodle sits beside the note instead of above it.
  /// Read from the scene: the wide card can hold this view wider than a screen that just folded, and
  /// the keyboard does not shrink the scene, so typing never swaps the layout.
  private var isWide: Bool {
    Self.isWide(sceneSize: layoutContext.size, asksMood: prompt.asksMood)
  }

  /// Return whether the doodle fits beside the note. The film is wider, so it does that only in landscape.
  static func isWide(sceneSize: CGSize, asksMood: Bool) -> Bool {
    sceneSize.width >= 600 && (!asksMood || sceneSize.width > sceneSize.height)
  }

  private var trimmedNote: String {
    noteText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var canSave: Bool {
    reel.mood != nil || !trimmedNote.isEmpty
  }

  private var maxWidth: CGFloat? {
    if isWide && prompt.asksNote { return 880 }
    return prompt.asksMood ? MoodFilmSheet.widest : nil
  }

  var body: some View {
    ZStack {
      // Full-screen blurred backdrop — tap to dismiss
      Rectangle()
        .fill(.ultraThinMaterial)
        .ignoresSafeArea()
        .onTapGesture {
          dismissPopup()
        }

      // Popup content — wrapped in spacers so it stays above the keyboard
      VStack(spacing: 0) {
        Spacer(minLength: 8)
        Group {
          if isWide && prompt.asksNote {
            wideLayout
          } else {
            stackedLayout
          }
        }
        // Not clipped: the film bends over the card's sides.
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.15), radius: 20, y: 10)
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, prompt.asksMood ? 16 : 32)
        // Prevent tap on popup from dismissing
        .onTapGesture {}
        .opacity(isAnimating ? 1.0 : 0.0)
        .animation(.easeInOut(duration: 0.2), value: isAnimating)
        // The film shrinks to what the keyboard leaves, so the card takes its height before the spacers.
        .layoutPriority(1)
        Spacer(minLength: 8)
      }
    }
    .alert("Couldn’t Save", isPresented: $saveFailed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Your answers are still here. Please try again.")
    }
    .hidesFeatureTips()
    .onAppear {
      isAnimating = true
      // With the film on screen the keyboard waits for a tap on the note.
      guard !prompt.asksMood else { return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        isTextFieldFocused = true
      }
    }
  }

  private var stackedLayout: some View {
    VStack(spacing: 0) {
      if prompt.asksMood {
        moodPicker
          .padding(.top, 20)
          .padding(.bottom, 12)
      } else {
        doodlePreview(side: 80)
          .padding(.top, 24)
          .padding(.bottom, 16)
      }

      if prompt.asksNote {
        if !makesRoomForKeyboard {
          promptTitle
            .padding(.bottom, prompt.asksMood ? 10 : 16)
        }
        noteEditor
          .padding(.horizontal, 20)
      }

      if !makesRoomForKeyboard {
        settingsHint
          .padding(.top, 12)
          .padding(.horizontal, 20)
      }

      HStack(spacing: 12) {
        cancelButton
        saveButton
      }
      .padding(.horizontal, 20)
      .padding(.top, makesRoomForKeyboard ? 12 : 20)
      .padding(.bottom, makesRoomForKeyboard ? 16 : 24)
    }
  }

  private var wideLayout: some View {
    HStack(alignment: .top, spacing: prompt.asksMood ? 32 : 20) {
      if prompt.asksMood {
        moodPicker
          .frame(width: 360)
      } else {
        doodlePreview(side: 160)
      }
      VStack(alignment: .leading, spacing: 12) {
        promptTitle
        noteEditor
        if prompt.asksMood { settingsHint }
        HStack(spacing: 12) {
          if !prompt.asksMood { settingsHint }
          Spacer(minLength: 0)
          cancelButton
            .frame(width: 140)
          saveButton
            .frame(width: 140)
        }
        .padding(.top, 4)
      }
    }
    .padding(24)
  }

  /// If `true`, the parts that are not needed while typing leave their height to the film.
  private var makesRoomForKeyboard: Bool {
    prompt.asksMood && isTextFieldFocused && !isWide
  }

  private var moodPicker: some View {
    VStack(spacing: 8) {
      MoodDayTitle(day: prompt.day)
      GeometryReader { proxy in
        let path = FilmPath(sheetWidth: proxy.size.width, height: proxy.size.height)
        MoodFilmStage(doodle: doodle, reel: reel, path: path)
          .frame(width: proxy.size.width, height: proxy.size.height)
      }
      .frame(minHeight: 110, maxHeight: FilmGauge.stage * 1.05)
      if !makesRoomForKeyboard {
        FilmCaption(mood: reel.mood)
          .frame(minHeight: 30)
      }
    }
  }

  private func doodlePreview(side: CGFloat) -> some View {
    FinishedDoodle(
      drawing: doodle?.drawingData, side: side, size: .card(Int(side * 3)),
      color: .appDrawingColor(forMonth: prompt.day.month)
    ) {
      DoodleRendererView(
        size: side,
        hasEntry: true,
        dotStyle: .present,
        drawingData: doodle?.drawingData,
        strokeColor: .appAccent,
        strokeMultiplier: 1.0,
        renderScale: 1.0
      )
    }
    .frame(width: side, height: side)
    .background(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(Color(UIColor.secondarySystemBackground))
    )
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private var promptTitle: some View {
    Text("Write something about this moment")
      .font(.appSubheadline())
      .foregroundStyle(.secondary)
  }

  private var noteEditor: some View {
    ScrollView {
      NoteTextEditor(text: $noteText, isFocused: $isTextFieldFocused)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)

      if noteText.count >= 2000 {
        Text("Character limit reached")
          .font(.caption2)
          .foregroundStyle(.red)
          .frame(maxWidth: .infinity, alignment: .trailing)
          .padding(.horizontal, 8)
          .padding(.bottom, 4)
      }
    }
    .scrollIndicators(.hidden)
    .scrollDismissesKeyboard(.never)
    .frame(maxWidth: .infinity, minHeight: makesRoomForKeyboard ? 72 : 120, maxHeight: makesRoomForKeyboard ? 96 : 160)
    .padding(4)
    .background(Color(UIColor.systemBackground))
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    // The editor is only as tall as its text, so the rest of the box starts typing too.
    .onTapGesture { isTextFieldFocused = true }
  }

  /// Helper text with a quick link to the setting that turns the prompt off.
  private var settingsHint: some View {
    HStack(spacing: 0) {
      Text("You can turn off this prompt in ")
        .font(.appFont(size: 10))
        .foregroundStyle(.secondary)
      Button {
        dismissPopup()
        // Small delay to let popup dismiss before navigating
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
          onNavigateToSettings()
        }
      } label: {
        Text("Settings > Customization")
          .font(.appFont(size: 10))
          .foregroundStyle(.blue)
      }
    }
  }

  private var cancelButton: some View {
    Button {
      dismissPopup()
    } label: {
      Text("Cancel")
        .font(.appHeadline())
        .foregroundColor(.primary)
        .frame(maxWidth: 237)
        .frame(height: 48)
        .background(.appTextSecondary.opacity(0.3))
        .clipShape(Capsule())
    }
  }

  private var saveButton: some View {
    Button {
      reel.finish()
      // The film may stop on no mood.
      guard canSave else { return }
      if onSave(reel.mood, trimmedNote) {
        dismissPopup()
      } else {
        saveFailed = true
      }
    } label: {
      Text("Save")
    }
    .buttonStyle(OnboardingButtonStyle())
    .disabled(!canSave)
  }

  private func dismissPopup() {
    isTextFieldFocused = false
    isAnimating = false
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      onDismiss()
    }
  }
}

#Preview("Mood and note") {
  AfterDoodlePopupPreview(asksMood: true, asksNote: true)
}

#Preview("Mood") {
  AfterDoodlePopupPreview(asksMood: true, asksNote: false)
}

#Preview("Note - Dark") {
  AfterDoodlePopupPreview(asksMood: false, asksNote: true)
    .preferredColorScheme(.dark)
}

private struct AfterDoodlePopupPreview: View {
  let asksMood: Bool
  let asksNote: Bool

  var body: some View {
    if let prompt = AfterDoodlePrompt(
      day: .today(), isFirstDoodle: true, settings: .init(asksMood: asksMood, asksNote: asksNote),
      hasMood: false, hasNote: false
    ) {
      AfterDoodlePopupView(
        prompt: prompt, doodle: Doodle(drawingData: createMockDrawingData()),
        onSave: { _, _ in true }, onDismiss: {}, onNavigateToSettings: {})
    }
  }
}
