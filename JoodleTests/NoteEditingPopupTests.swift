import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct NoteEditingPopupTests {
  @Test(arguments: [true, false])
  func savesTheFinalCompositionUnlessTheNoteIsDiscarded(discarding: Bool) async throws {
    var draft = ""
    let binding = Binding(get: { draft }, set: { draft = $0 })
    let editor = NoteTextEditor(text: binding, isFocused: .constant(true))
    let coordinator = editor.makeCoordinator()
    let host = try HostedView(Color.clear, size: CGSize(width: 390, height: 844))
    defer { host.close() }
    let view = UITextView(frame: host.window.bounds)
    view.delegate = coordinator
    host.window.addSubview(view)
    host.window.makeKeyAndVisible()
    try #require(view.becomeFirstResponder())
    view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
    try #require(view.markedTextRange != nil)
    var saved: String?
    let popup = NoteEditingPopupView(initialText: "original", onSave: { saved = $0; return true }, onDismiss: {})

    popup.saveAfterKeyboardDismissal(binding, discarding: discarding)
    view.insertText("你")
    view.resignFirstResponder()
    try #require(draft == "你")
    try await Task.sleep(for: .milliseconds(500))
    #expect(saved == (discarding ? "original" : "你"))
  }
}
