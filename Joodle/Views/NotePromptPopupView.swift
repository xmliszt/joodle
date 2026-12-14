//
//  NotePromptPopupView.swift
//  Joodle
//
//  Created by Claude on 2025.
//

import SwiftUI

struct NotePromptPopupView: View {
  @Binding var isPresented: Bool
  let onSave: (String) -> Void
  let onNavigateToSettings: () -> Void

  /// The raw drawing data of the doodle the user just drew, used to render a preview.
  var drawingData: Data? = nil

  @State private var noteText: String = ""
  @State private var isAnimating: Bool = false
  @State private var isTextFieldFocused: Bool = false
  /// `true` on a wide landscape screen: the doodle sits beside the note
  /// instead of above it.
  @State private var isWide = false

  private var canSave: Bool {
    !noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    ZStack {
      // Full-screen blurred backdrop — tap to dismiss
      Rectangle()
        .fill(.ultraThinMaterial)
        .ignoresSafeArea()
        // Measured on the backdrop, which the keyboard doesn't shrink, so the
        // layout never swaps (and drops the editor's focus) as it comes up.
        .onGeometryChange(for: Bool.self) { proxy in
          proxy.size.width >= 600 && proxy.size.width > proxy.size.height
        } action: { isWide = $0 }
        .onTapGesture {
          dismissPopup()
        }

      // Popup content — wrapped in spacers so it stays above the keyboard
      VStack {
        Spacer()
        Group {
          if isWide {
            wideLayout
          } else {
            stackedLayout
          }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.15), radius: 20, y: 10)
        .frame(maxWidth: isWide ? 880 : nil)
        .padding(.horizontal, 32)
        // Prevent tap on popup from dismissing
        .onTapGesture {}
        // Opacity animation
        .opacity(isAnimating ? 1.0 : 0.0)
        .animation(.easeInOut(duration: 0.2), value: isAnimating)
        Spacer()
      }
    }
    .onAppear {
      isAnimating = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        isTextFieldFocused = true
      }
    }
  }

  private var stackedLayout: some View {
    VStack(spacing: 0) {
      VStack(spacing: 16) {
        doodlePreview(side: 80)
        promptTitle
      }
      .padding(.top, 24)
      .padding(.bottom, 16)

      noteEditor
        .padding(.horizontal, 20)

      settingsHint
        .padding(.top, 12)
        .padding(.horizontal, 20)

      HStack(spacing: 12) {
        cancelButton
        saveButton
      }
      .padding(.horizontal, 20)
      .padding(.top, 20)
      .padding(.bottom, 24)
    }
  }

  private var wideLayout: some View {
    HStack(alignment: .top, spacing: 20) {
      doodlePreview(side: 160)
      VStack(alignment: .leading, spacing: 12) {
        promptTitle
        noteEditor
        HStack(spacing: 12) {
          settingsHint
          Spacer(minLength: 12)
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

  private func doodlePreview(side: CGFloat) -> some View {
    DoodleRendererView(
      size: side,
      hasEntry: true,
      dotStyle: .present,
      drawingData: drawingData,
      strokeColor: .appAccent,
      strokeMultiplier: 1.0,
      renderScale: 1.0
    )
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
    .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 160)
    .padding(4)
    .background(Color(UIColor.systemBackground))
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
      let trimmedNote = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
      onSave(trimmedNote)
      isAnimating = false
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        isPresented = false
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
      isPresented = false
    }
  }
}

#Preview("Note Prompt Popup") {
  @Previewable @State var isPresented = true

  ZStack {
    Color.white
      .ignoresSafeArea()

    if isPresented {
      NotePromptPopupView(
        isPresented: $isPresented,
        onSave: { note in
          print("Saved note: \(note)")
        },
        onNavigateToSettings: {
          print("Navigate to settings")
        },
        drawingData: createMockDrawingData()
      )
    }
  }
}

#Preview("Note Prompt Popup - Dark") {
  @Previewable @State var isPresented = true

  ZStack {
    Color.black
      .ignoresSafeArea()

    if isPresented {
      NotePromptPopupView(
        isPresented: $isPresented,
        onSave: { note in
          print("Saved note: \(note)")
        },
        onNavigateToSettings: {
          print("Navigate to settings")
        },
        drawingData: createMockDrawingData()
      )
    }
  }
  .preferredColorScheme(.dark)
}
