//
//  EntryEditingView.swift
//  Joodle
//
//  Created by Li Yuxuan on 10/8/25.
//

import SwiftData
import SwiftUI
import Combine

struct EntryEditingView: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.modelContext) private var modelContext
  @Environment(\.locale) private var locale
  @Environment(\.layoutContext) private var layoutContext
  @Environment(\.layoutSpec) private var layoutSpec
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

  private let date: Date?
  private let selectedEntry: DayEntry?
  private let onOpenDrawingCanvas: ((Int) -> Void)?
  private let onFocusChange: ((Bool) -> Void)?
  private let mockStore: MockDataStore?
  private let tutorialMode: Bool
  private let onEntryModalChange: ((Bool) -> Void)?
  private let showReminderSheetBinding: Binding<Bool>?
  /// Called when the user taps the note area to begin editing. Provides initial text and a save
  /// handler, which returns `false` if the text could not be saved. The parent is responsible for
  /// presenting NoteEditingPopupView so it can be overlaid on the full screen for a proper blur
  /// effect.
  private let onNoteEditRequested: ((String, @escaping (String) -> Bool) -> Void)?
  /// Called when EntryEditingView wants to proactively close the note-editing popup (e.g. on date
  /// change). The parent should dismiss NoteEditingPopupView in response.
  private let onNoteEditDismissed: (() -> Void)?
  /// Pass the slot that opened the menu, or nil in the tutorial.
  private let onMoveDrawingRequested: ((DayEntry.DrawingSlot?) -> Void)?
  /// When true, tapping the drawing display does NOT open the drawing canvas.
  /// Used during the moveDrawing tutorial step so the user must use the context menu.
  private let disableDrawingTap: Bool
  /// Called with the carousel page on screen whenever it changes.
  private let onDisplayedDoodleChange: ((Int) -> Void)?
  /// Called when the user taps the mood button, which only mood view shows.
  private let onMoodRequested: (() -> Void)?
  /// How mood view draws the day, `nil` in doodle view.
  private let moodStyle: MoodDayStyle?
  /// `true` if the header's toolbar items show in the Duo's sensor bar now;
  /// `false` to hide them.
  private let showsSensorBarControls: Bool

  init(
    date: Date?,
    entry: DayEntry? = nil,
    onOpenDrawingCanvas: ((Int) -> Void)? = nil,
    onFocusChange: ((Bool) -> Void)? = nil,
    mockStore: MockDataStore? = nil,
    tutorialMode: Bool = false,
    showReminderSheetBinding: Binding<Bool>? = nil,
    onEntryModalChange: ((Bool) -> Void)? = nil,
    onNoteEditRequested: ((String, @escaping (String) -> Bool) -> Void)? = nil,
    onNoteEditDismissed: (() -> Void)? = nil,
    onMoveDrawingRequested: ((DayEntry.DrawingSlot?) -> Void)? = nil,
    onDisplayedDoodleChange: ((Int) -> Void)? = nil,
    onMoodRequested: (() -> Void)? = nil,
    disableDrawingTap: Bool = false,
    moodStyle: MoodDayStyle? = nil,
    showsSensorBarControls: Bool = true
  ) {
    self.date = date
    self.selectedEntry = entry
    self.onOpenDrawingCanvas = onOpenDrawingCanvas
    self.onFocusChange = onFocusChange
    self.mockStore = mockStore
    self.tutorialMode = tutorialMode
    self.onEntryModalChange = onEntryModalChange
    self.showReminderSheetBinding = showReminderSheetBinding
    self.onNoteEditRequested = onNoteEditRequested
    self.onNoteEditDismissed = onNoteEditDismissed
    self.onMoveDrawingRequested = onMoveDrawingRequested
    self.onDisplayedDoodleChange = onDisplayedDoodleChange
    self.onMoodRequested = onMoodRequested
    self.disableDrawingTap = disableDrawingTap
    self.moodStyle = moodStyle
    self.showsSensorBarControls = showsSensorBarControls
    _textContent = State(initialValue: entry?.body ?? "")
    _entry = State(initialValue: entry)
    _displayedDay = State(initialValue: date.map(CalendarDate.from))
  }

  @State private var showDeleteConfirmation = false
  @State private var entryChangeFailed = false
  @State private var doodlePendingDeletion: DayEntry.DrawingSlot?
  @State private var currentTime = Date()
  @State private var isTimerActive = false
  @State private var textContent: String = ""
  @State private var isEditingNote: Bool = false
  @State private var entry: DayEntry?
  /// Currently displayed page in the doodle carousel. Equals `doodleCount` when
  /// the trailing "+" placeholder page is showing.
  @State private var carouselIndex: Int = 0
  /// Rebuild the pager on photo day changes and swaps to avoid showing an intermediate card.
  @State private var pagerVersion = 0
  @State private var swappedDrawing: Data?
  @State private var displayedDay: CalendarDate?
  @State private var stickerSource: StickerSource?
  @State private var showButtons = true
  @State private var _showReminderSheetInternal = false
  @StateObject private var reminderManager = ReminderManager.shared

  /// Track the view's top Y position in global coordinate space for dynamic drawing sizing
  @State private var topYPosition: CGFloat = 0
  /// Track the container width for calculating max drawing size
  @State private var containerWidth: CGFloat = 0

  /// Calculate dynamic drawing size based on the view's top Y position
  /// At 0.5 split (top Y at ~50% of screen), use 160x160
  /// At 0.15 split (top Y at ~15% of screen), use full width
  private var drawingDisplaySize: CGFloat {
    let minDrawingSize: CGFloat = 160
    // `containerWidth` is measured outside the 20pt content padding, so
    // `containerWidth - 40` is already the paged carousel's page width. A card
    // that wide touches its neighbours with no gap, so keep the largest card a
    // little shy of full width to give adjacent doodles breathing room.
    let padding: CGFloat = 40 // cancels the 20pt-per-side content padding
    let carouselGap: CGFloat = 44 // keeps the max card shy of full width
    let maxDrawingSize = max(minDrawingSize, containerWidth - padding - carouselGap)

    let sceneHeight = layoutContext.size.height
    guard sceneHeight > 0 else { return 160 }

    // Use absolute Y position thresholds instead of ratio
    // This accounts for safe area insets and drag handle offset
    // Compact threshold: when top Y is around half screen height (~420pt on iPhone)
    // Expanded threshold: must be >= topYPosition at 0.15 split (safeAreaTop + 0.15*containerHeight + dragHandle ≈ 180-205pt depending on device)
    let compactYThreshold: CGFloat = sceneHeight * 0.48
    let expandedYThreshold: CGFloat = sceneHeight * 0.26

    if topYPosition >= compactYThreshold {
      return minDrawingSize
    } else if topYPosition <= expandedYThreshold {
      return maxDrawingSize
    } else {
      // Linear interpolation between 160 and maxDrawingSize
      // As topYPosition goes from compactYThreshold to expandedYThreshold, progress goes from 0 to 1
      let progress = (compactYThreshold - topYPosition) / (compactYThreshold - expandedYThreshold)
      return minDrawingSize + (maxDrawingSize - minDrawingSize) * progress
    }
  }

  /// Computed property that uses binding if provided, otherwise uses internal state
  private var showReminderSheet: Bool {
    get {
      showReminderSheetBinding?.wrappedValue ?? _showReminderSheetInternal
    }
  }

  private func setShowReminderSheet(_ value: Bool) {
    if let binding = showReminderSheetBinding {
      binding.wrappedValue = value
    } else {
      _showReminderSheetInternal = value
    }
  }

  /// Whether we're in mock/tutorial mode
  private var isMockMode: Bool {
    mockStore != nil
  }

  /// Get mock entry for current date
  private var mockEntry: MockDayEntry? {
    guard let mockStore = mockStore, let date = date else { return nil }
    return mockStore.getEntry(for: date)
  }

  /// Drawing data to display - from mock or real entry
  private var displayDrawingData: Data? {
    if isMockMode {
      return mockEntry?.drawingData
    }
    return entry?.drawingData
  }

  /// Whether the current entry has a drawing that can be moved
  private var hasDrawing: Bool {
    if isMockMode {
      return mockEntry?.drawingData != nil && !(mockEntry?.drawingData?.isEmpty ?? true)
    }
    return entry?.drawingData != nil && !(entry?.drawingData?.isEmpty ?? true)
  }

  /// Whether there's an entry with content
  private var hasEntryContent: Bool {
    if isMockMode {
      return mockEntry?.hasContent ?? false
    }
    return entry != nil && (!entry!.body.isEmpty || entry!.drawingData != nil)
  }

  /// `true` if the header's buttons are toolbar items in the Duo's sensor bar;
  /// `false` when they stay in the header.
  private var controlsInBar: Bool {
    // The tutorial highlights the header buttons by their frames, which
    // toolbar items don't expose.
    layoutSpec.controlsInSensorBar && !tutorialMode
  }

  private var showsHeaderButtons: Bool {
    showButtons && !controlsInBar
  }

  private var isToday: Bool {
    guard let date else { return false }
    return Calendar.current.isDateInToday(date)
  }

  private var isFuture: Bool {
    guard let date else { return false }
    return date > Date()
  }

  private var weekdayLabel: String {
    guard let date else { return "" }
    if isToday { return String(localized: "Today") }
    // Format to weekday (e.g. Monday, Tuesday)
    let formatter = DateFormatter()
    formatter.locale = .autoupdatingCurrent
    formatter.calendar = .autoupdatingCurrent
    formatter.setLocalizedDateFormatFromTemplate("EEEE")
    return formatter.string(from: date)
  }

  /// Show count down text for future entry with body
  private var countdownText: String? {
    guard let date else { return nil }
    guard isFuture else { return nil }

    // In mock mode, check mock entry
    if isMockMode {
      guard mockEntry != nil && (mockEntry!.hasContent) else { return nil }
    } else {
      // Guard: only show countdown if at least there is body text, or drawing.
      guard entry != nil && (!entry!.body.isEmpty || entry!.drawingData != nil) else { return nil }
    }

    return CountdownHelper.countdownText(from: currentTime, to: date, locale: locale)
  }

  /// Check if reminder exists for current date
  private var hasReminder: Bool {
    guard let date else { return false }
    // Use CalendarDate for timezone-agnostic date string
    let dateString = CalendarDate.from(date).dateString
    if isMockMode {
      return mockStore?.hasReminder(for: dateString) ?? false
    }
    return reminderManager.getReminder(for: dateString) != nil
  }

  private var selectedEntrySignature: String {
    guard let entry = selectedEntry else { return "nil" }
    return "\(ObjectIdentifier(entry))::\(entry.dateString)::\(entry.body)::\(entry.drawingData?.hashValue ?? 0)"
  }

  private func setEditingNotePresented(_ value: Bool) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      isEditingNote = value
    }
    if value {
      guard let date else { return }
      let draft = DayEntry.NoteDraft(date: date, entry: entry, initialText: textContent)
      onNoteEditRequested?(textContent) { text in
        if isMockMode {
          textContent = text
          saveMockNote(text: text, for: date)
        } else {
          do {
            if try draft.save(text, in: modelContext) {
              WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext)
            }
          } catch {
            return false
          }
          entry = fetchEntry(for: date)
          textContent = entry?.body ?? ""
        }
        setEditingNotePresented(false)
        return true
      }
    } else {
      onNoteEditDismissed?()
    }
  }

  /// The slot the header pencil edits: the currently viewed carousel page,
  /// clamped so it never exceeds the "new slot" index (`doodleCount`).
  private var headerEditIndex: Int {
    let count = entry?.doodleCount ?? 0
    return min(max(0, carouselIndex), count)
  }

  private var dayButtons: Set<DayHeaderButton> {
    guard let date else { return [] }
    return DayHeaderButton.buttons(for: .from(date), inMoodView: moodStyle != nil)
  }

  @ViewBuilder
  private var moodButton: some View {
    if dayButtons.contains(.mood), !isEditingNote, showButtons {
      DayMoodButton(mood: moodStyle?.mood, inSensorBar: controlsInBar) { onMoodRequested?() }
        .transition(.opacity)
    }
  }

  @ViewBuilder
  private var stickerButton: some View {
    if dayButtons.contains(.sticker) && !isMockMode && !isEditingNote && showButtons, let entry,
      let selection = StickerSource(
        doodles: entry.doodles, index: carouselIndex,
        ink: UIColor(Color.appDrawingColor(forMonth: entry.month)), style: colorScheme == .dark ? .dark : .light
      )
    {
      Button {
        stickerSource = selection
      } label: {
        Label {
          Text("Add to Joodle Stickers")
        } icon: {
          let icon = StickerIcon().frame(width: 20, height: 20)
          // The Duo's sensor bar shows only pictures; any other icon falls back to the title.
          let picture: UIImage? = {
            guard controlsInBar else { return nil }
            let renderer = ImageRenderer(content: icon)
            renderer.scale = UITraitCollection.current.displayScale
            return renderer.uiImage?.withRenderingMode(.alwaysTemplate)
          }()
          if let picture {
            Image(uiImage: picture)
          } else {
            icon
          }
        }
        .applyIf(!controlsInBar) {
          $0.labelStyle(.iconOnly)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
      }
      .applyIf(!controlsInBar) { $0.circularGlassButton() }
      .tint(.primary)
      .accessibilityLabel("Add to Joodle Stickers")
      .transition(.opacity)
    }
  }

  @ViewBuilder
  private var headerMoodAndStickerButtons: some View {
    if showsHeaderButtons {
      moodButton
      stickerButton
    }
  }

  /// If `true`, the day has a doodle that shows its photo.
  private var showsPhoto: Bool {
    entry?.drawingBytes.contains { PhotoLink.read($0)?.role == .kept } ?? false
  }

  private func isCurrentDoodle(_ slot: DayEntry.DrawingSlot?) -> Bool {
    isMockMode || (try? slot?.moveSource(in: ModelContext(modelContext.container))) != nil
  }

  /// Horizontal paged carousel of the day's doodles plus a trailing "+"
  /// placeholder page (shown whenever the day can still add a doodle). On an
  /// empty day the placeholder is the only page — the default entry point.
  @ViewBuilder
  private var doodleCarousel: some View {
    let doodles = entry?.doodles ?? []
    let canAdd = entry?.canAddDoodle ?? true
    let placeholderIndex = doodles.count
    let pageCount = doodles.count + (canAdd ? 1 : 0)
    // A pager that fades out keeps its page, and a swipe that ends in it turns no page of the new day.
    let page = carouselIndex
    let pager = pagerVersion

    VStack(spacing: 12) {
      ZStack {
        TabView(selection: Binding(get: { page }, set: { if pager == pagerVersion { carouselIndex = $0 } })) {
          ForEach(Array(doodles.enumerated()), id: \.element.id) { index, doodle in
            let slot = entry?.calendarDate.map { DayEntry.DrawingSlot(date: $0, entry: entry, index: index) }
            let neighbors = entry?.swapTargets(for: index) ?? []
            DoodleCardView(
              entry: entry,
              doodle: doodle,
              isPlaceholder: false,
              immediateAppear: swappedDrawing == doodle.drawingData,
              size: drawingDisplaySize,
              tint: moodStyle?.doodleColor,
              onTap: { onOpenDrawingCanvas?(index) }
            )
            .overlay(alignment: .bottomTrailing) { moodFaceBesideDoodle }
            .contextMenu {
              Button {
                guard isCurrentDoodle(slot) else { return }
                onOpenDrawingCanvas?(index)
              } label: {
                Label("Edit Doodle", systemImage: "pencil")
              }
              if let slot {
                ForEach(neighbors, id: \.index) { neighbor in
                  Button {
                    Task { await swapDoodle(slot, with: neighbor) }
                  } label: {
                    if neighbor.index < index {
                      Label("Swap with Left", systemImage: "arrow.left")
                    } else {
                      Label("Swap with Right", systemImage: "arrow.right")
                    }
                  }
                }
              }
              Button {
                guard isCurrentDoodle(slot) else { return }
                onMoveDrawingRequested?(slot)
              } label: {
                Label("Move to Another Date", systemImage: "arrow.up.right.square")
              }
              Button(role: .destructive) {
                doodlePendingDeletion = slot
              } label: {
                Label(String(localized: "Delete Doodle"), systemImage: "trash")
              }
            }
            .frame(maxWidth: .infinity)
            .tag(index)
          }

          if canAdd {
            DoodleCardView(
              entry: entry,
              doodle: nil,
              isPlaceholder: true,
              immediateAppear: false,
              size: drawingDisplaySize,
              tint: nil,
              onTap: { onOpenDrawingCanvas?(placeholderIndex) }
            )
            .frame(maxWidth: .infinity)
            .tag(placeholderIndex)
          }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        // A card fades as one picture. Without the group its background fades on its own and covers the photo below.
        .compositingGroup()
        // The old day fades out over the new one. A pager that changes its pages itself shows an empty card first.
        .id(pagerVersion)
        .zIndex(-Double(pagerVersion))
        .transition(.asymmetric(insertion: .identity, removal: .opacity.combined(with: .withoutTaps)))
      }
      .frame(height: drawingDisplaySize)
      .animation(.easeOut(duration: 0.2), value: pagerVersion)
      .animation(.springFkingSatifying, value: drawingDisplaySize)
      // Nudge the user to swipe past their first doodle to add another. Only
      // eligible once the day has at least one doodle and can still hold more;
      // a swipe of the carousel (a drag) retires it via `.touch`.
      .featureTip(
        FeatureTipDefinitions.AnchorID.multiDoodleCarousel,
        isEnabled: !doodles.isEmpty && canAdd,
        resolution: .touch
      )

      // Page indicator: a dot per doodle, a "+" for the placeholder page.
      if pageCount > 1 {
        HStack(spacing: 6) {
          ForEach(0..<pageCount, id: \.self) { index in
            let isPlaceholderDot = canAdd && index == placeholderIndex
            Group {
              if isPlaceholderDot {
                Image(systemName: "plus")
                  .font(.system(size: 7, weight: .bold))
                  .frame(width: 7, height: 7)
              } else {
                Circle()
                  .frame(width: 6, height: 6)
              }
            }
            .foregroundColor(index == carouselIndex ? detailAccent : .secondaryTextColor.opacity(0.3))
          }
        }
        .animation(.easeInOut(duration: 0.2), value: carouselIndex)
        .animation(.easeInOut(duration: 0.2), value: pageCount)
      }
    }
    .frame(maxWidth: .infinity)
  }

  var body: some View {
    if date == nil && !layoutSpec.splitIsResizable {
      emptyState
    } else {
      entryContent
        .modifier(StickerPresentation(source: $stickerSource))
    }
  }

  /// The day's mood as a shape, in the gap between the doodle card and the panel's edge.
  @ViewBuilder
  private var moodFaceBesideDoodle: some View {
    if differentiateWithoutColor, let mood = moodStyle?.mood {
      MoodFaceView(mood: mood, side: 22)
        .offset(x: 22)
        .allowsHitTesting(false)
    }
  }

  /// The accent of the day's details. Mood view keeps color for moods.
  private var detailAccent: Color { moodStyle == nil ? .appAccent : .textColor }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Image(systemName: "calendar")
        .font(.system(size: 28, weight: .light))
      Text("Tap a day to add a doodle or a note")
        .font(.appSubheadline())
        .multilineTextAlignment(.center)
    }
    .foregroundColor(.secondaryTextColor)
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.backgroundColor)
  }

  private var dateInset: CGFloat {
    guard showsHeaderButtons && !isEditingNote else { return 0 }
    return hasEntryContent && !isMockMode ? 104 : 52
  }

  private var entryDate: some View {
    VStack(spacing: 2) {
      if let date {
        let fullDate = CalendarDate.from(date).displayStringWithoutYear
        ViewThatFits(in: .horizontal) {
          Text(fullDate).fixedSize()
          Text(date, format: .dateTime.day().month(.abbreviated)).fixedSize()
          Text(date, format: .dateTime.day().month(.defaultDigits))
        }
        .accessibilityLabel(fullDate)
        .font(.appHeadline())
        .foregroundColor(.textColor)
      }
      if let countdown = countdownText {
        Text(countdown)
          .font(.appSubheadline())
          .foregroundColor(detailAccent.opacity(0.7))
      } else {
        Text(weekdayLabel)
          .font(.appSubheadline())
          .foregroundColor(isToday ? detailAccent : .secondaryTextColor)
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
    .accessibilityValue(moodStyle?.accessibilityValue.map { Text($0) } ?? Text(verbatim: ""))
  }

  private var entryContent: some View {
    ZStack {
      VStack(alignment: .leading, spacing: 0) {
        // Spacer for header
        Rectangle()
          .fill(.clear)
          .frame(maxWidth: .infinity, maxHeight: 28)

        // Note content
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize {
              entryDate.padding(.bottom, 12)
            }

            // Drawing content
            if isMockMode {
              // Tutorial/mock mode keeps its single mock card (no carousel).
              if let drawingData = displayDrawingData, !drawingData.isEmpty {
                VStack(alignment: .center, spacing: 8) {
                  // In mock mode, create a temporary DayEntry for display
                  let tempEntry = DayEntry(
                    body: mockEntry?.body ?? "",
                    createdAt: date ?? Date(),
                    drawingData: drawingData
                  )
                  DrawingDisplayView(
                    entry: tempEntry,
                    displaySize: drawingDisplaySize,
                    animateDrawing: true
                  )
                  .frame(width: drawingDisplaySize, height: drawingDisplaySize)
                  .background(.appSurface)
                  .clipShape(RoundedRectangle(cornerRadius: 20))
                  .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20))
                  .animation(.springFkingSatifying, value: drawingDisplaySize)
                  .onTapGesture {
                    guard !disableDrawingTap else { return }
                    onOpenDrawingCanvas?(0)
                  }
                  .contextMenu {
                    // In tutorial view, only show the move option
                    Button {
                      onMoveDrawingRequested?(nil)
                    } label: {
                      Label(String(localized: "Move to Another Date"), systemImage: "arrow.up.right.square")
                    }
                  }
                  .tutorialHighlightAnchor("entryDrawing", isEnabled: tutorialMode)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
              }
            } else {
              doodleCarousel
            }

            // Note text display — tappable to open the editing popup
            Button {
              setEditingNotePresented(true)
            } label: {
              ZStack(alignment: .topLeading) {
                Text(textContent.isEmpty ? " " : textContent)
                  .font(.appBody())
                  .lineSpacing(4)
                  .foregroundColor(.textColor)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.vertical, 12)
                if textContent.isEmpty {
                  Text("Tap to write a note...")
                    .font(.appBody())
                    .foregroundColor(.textColor.opacity(0.3))
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
            }
            .buttonStyle(NoteDisplayButtonStyle())
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          // Offset the header part
          .padding(.vertical, 32)
        }
        .scrollDismissesKeyboard(.never)
      }
      .padding(20)
      .background(
        GeometryReader { geometry in
          Color.backgroundColor
            .onAppear {
              let frame = geometry.frame(in: .global)
              topYPosition = frame.minY
              containerWidth = frame.width
            }
            .onChange(of: geometry.frame(in: .global)) { _, newFrame in
              let newY = newFrame.minY
              let newWidth = newFrame.width
              guard newY != topYPosition || newWidth != containerWidth else { return }
              topYPosition = newY
              containerWidth = newWidth
            }
        }
      )
      .onAppear {
        // Load entry first
        guard let date else { return }

        if isMockMode {
          // Load from mock store
          textContent = mockStore?.getEntry(for: date)?.body ?? ""
        } else {
          refreshEntryState(for: date, preserveUserInput: false)
        }
        // Then start timer
        startTimerIfNeeded()
      }
      .onChange(of: date) { _, newValue in
        displayedDay = newValue.map(CalendarDate.from)
        swappedDrawing = nil
        // Close popup if open
        setEditingNotePresented(false)

        // Update entry if got new date
        if let newDate = newValue {
          if isMockMode {
            // Load from mock store
            textContent = mockStore?.getEntry(for: newDate)?.body ?? ""
          } else {
            let hadPhoto = showsPhoto
            refreshEntryState(for: newDate, preserveUserInput: false)
            if hadPhoto || showsPhoto { pagerVersion += 1 }
          }
        }
      }
      .onChange(of: selectedEntrySignature) { _, _ in
        // Skip in mock mode
        guard !isMockMode else { return }
        guard let date else { return }
        refreshEntryState(for: date, preserveUserInput: isEditingNote)
      }
      .onChange(of: showReminderSheet || stickerSource != nil || showDeleteConfirmation || doodlePendingDeletion != nil || entryChangeFailed) {
        _, presented in onEntryModalChange?(presented)
      }
      .onChange(of: carouselIndex, initial: true) { _, index in
        onDisplayedDoodleChange?(index)
      }
      .onChange(of: entry) { _, _ in
        // Skip in mock mode
        guard !isMockMode else { return }

        // A new entry (typically a date change) opens the carousel on whichever
        // doodle the grid is currently cross-fading to — computed from the same
        // time-deterministic formula the grid cell uses — so tapping a day shows
        // the doodle the user was looking at, not always the first.
        carouselIndex = DoodleCarouselCell.displayedIndex(
          count: entry?.doodleCount ?? 0,
          seed: entry?.dateString ?? ""
        )

        // Restart timer when entry changes (loaded or modified)
        startTimerIfNeeded()
      }
      .onChange(of: isEditingNote) { _, newValue in
        onFocusChange?(newValue)

        // When editing begins, hide header buttons immediately
        if newValue {
          showButtons = false
        }
        // When editing ends, delay button appearance for smooth transition
        else {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation(.easeIn(duration: 0.25)) {
              showButtons = true
            }
          }
        }
      }
      .onDisappear {
        stopTimer()
      }
      /// Timer for countdown updates (no longer needed since we show "Tomorrow" for <= 1 day)
      .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
        // Only update if timer is active and we still need updates
        // Note: needsRealTimeUpdates now returns false, so this is effectively disabled
        guard isTimerActive && needsRealTimeUpdates else { return }
        currentTime = Date()
      }
      .confirmationDialog("Delete Day Entry", isPresented: $showDeleteConfirmation) {
        Button("Delete", role: .destructive, action: deleteEntry)
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Delete all notes and doodles for this day? This cannot be undone.")
      }
      .confirmationDialog(
        "Delete Doodle",
        isPresented: Binding(
          get: { doodlePendingDeletion != nil },
          set: { if !$0 { doodlePendingDeletion = nil } }
        ),
        presenting: doodlePendingDeletion
      ) { slot in
        Button("Delete", role: .destructive) { deleteDoodle(slot) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("Delete this doodle? This cannot be undone.")
      }
      .alert("Error", isPresented: $entryChangeFailed) {
        Button("OK", role: .cancel) {}
      } message: {
        Text("A system error occurred. Please try again later.")
      }
      .toolbar { sensorBarToolbarItems }
      .sheet(isPresented: showReminderSheetBinding ?? $_showReminderSheetInternal) {
        if let date {
          ReminderSheet(
            dateString: CalendarDate.from(date).dateString,
            entryBody: isMockMode ? mockEntry?.body : entry?.body,
            mockStore: mockStore
          )
          .presentationDetents([.height(280)])
          .sheetBesideSensorBar(colorScheme: colorScheme)
          .presentationDragIndicator(.visible)
        }
      }

      // Header with date and edit button
      VStack {
        ZStack {
          // Anchor ZStack to a fixed height so the center date label never
          // shifts vertically when left/right buttons appear or disappear.
          Color.clear.frame(height: 44)

          // Left side - Reminder button
          HStack {
            if #available(iOS 26.0, *) {
              GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                  // Reminder Button
                  // - only show when:
                  //   - the day has it (see `DayHeaderButton`)
                  //   - and not editing
                  //   - and should show buttons
                  if dayButtons.contains(.reminder) && !isEditingNote && showsHeaderButtons {
                    Button {
                      setShowReminderSheet(true)
                    } label: {
                      if hasReminder {
                        Image(systemName: "alarm.waves.left.and.right.fill")
                          .symbolEffect(.wiggle.byLayer, options: .nonRepeating)
                      } else {
                        Image(systemName: "alarm")
                      }
                    }
                    .circularGlassButton(tintColor: hasReminder ? .appAccent : nil)
                    .applyIf(tutorialMode && isFuture) { view in
                      // Only register bellIcon anchor for future dates (addReminder tutorial needs this)
                      // This prevents capturing wrong frames during transitions from non-future entries
                      view.tutorialHighlightAnchor(.bellIcon, cornerRadius: 22)
                    }
                    .transition(.opacity)
                  }
                  headerMoodAndStickerButtons
                }
              }
              .animation(.springFkingSatifying, value: isEditingNote)
              .animation(.springFkingSatifying, value: hasEntryContent)
            } else {
              HStack(spacing: 8) {
                // Reminder Button
                // - only show when:
                //   - the day has it (see `DayHeaderButton`)
                //   - and not editing
                //   - and should show buttons
                if dayButtons.contains(.reminder) && !isEditingNote && showsHeaderButtons {
                  Button {
                    setShowReminderSheet(true)
                  } label: {
                    if hasReminder {
                      if #available(iOS 18.0, *) {
                        Image(systemName: "alarm.waves.left.and.right.fill")
                          .symbolEffect(.wiggle.byLayer, options: .nonRepeating)
                      } else {
                        // Fallback on earlier versions
                        Image(systemName: "alarm.waves.left.and.right.fill")
                      }
                    } else {
                      Image(systemName: "alarm")
                    }
                  }
                  .circularGlassButton(tintColor: hasReminder ? .appAccent : nil)
                  .applyIf(tutorialMode && isFuture) { view in
                    // Only register bellIcon anchor for future dates (addReminder tutorial needs this)
                    // This prevents capturing wrong frames during transitions from non-future entries
                    view.tutorialHighlightAnchor(.bellIcon, cornerRadius: 22)
                  }
                  .transition(.opacity)
                }
                headerMoodAndStickerButtons
              }
              .animation(.springFkingSatifying, value: isEditingNote)
              .animation(.springFkingSatifying, value: hasEntryContent)
          }
          Spacer()
        }

        if !typeSize.isAccessibilitySize {
          entryDate
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, dateInset)
        }

        // Right side - Delete, Drawing buttons
        HStack {
          Spacer()
          if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
              HStack(spacing: 8) {
                // Delete entry button - only in real mode
                if hasEntryContent && !isEditingNote && showsHeaderButtons && !isMockMode {
                  Button {
                    showDeleteConfirmation = true
                  } label: {
                    Image(systemName: "trash")
                  }
                  .circularGlassButton(tintColor: .red)
                  .transition(.opacity)
                }

                // Drawing canvas button
                if !isEditingNote && showsHeaderButtons {
                  Button {
                    self.onOpenDrawingCanvas?(headerEditIndex)
                  } label: {
                    Image(systemName: "scribble.variable")
                  }
                  .circularGlassButton()
                  .applyIf(tutorialMode) { view in
                    view.tutorialHighlightAnchor(.paintButton, cornerRadius: 22)
                  }
                  .transition(.opacity)
                }
              }
            }
            .animation(.springFkingSatifying, value: isEditingNote)
            .animation(.springFkingSatifying, value: hasEntryContent)
          } else {
            // Fallback on earlier versions
            HStack(spacing: 8) {
              // Delete entry button - only in real mode
              if hasEntryContent && !isEditingNote && showsHeaderButtons && !isMockMode {
                Button {
                  showDeleteConfirmation = true
                } label: {
                  Image(systemName: "trash")
                }
                .circularGlassButton(tintColor: .red)
                .transition(.opacity)
              }

              // Drawing canvas button
              if !isEditingNote && showsHeaderButtons {
                Button {
                  self.onOpenDrawingCanvas?(headerEditIndex)
                } label: {
                  Image(systemName: "scribble.variable")
                }
                .circularGlassButton()
                .applyIf(tutorialMode) { view in
                  view.tutorialHighlightAnchor(.paintButton, cornerRadius: 22)
                }
                .transition(.opacity)
              }
            }
            .animation(.springFkingSatifying, value: isEditingNote)
            .animation(.springFkingSatifying, value: hasEntryContent)
          }
        }
      }
      .frame(height: 60, alignment: .top)
      .background(
        ZStack {
          Rectangle().fill(.backgroundColor)  // blur layer

          LinearGradient(
            gradient: Gradient(stops: [
              .init(color: Color.black.opacity(1.0), location: 0.0),
              .init(color: Color.black.opacity(0.0), location: 0.4),
              .init(color: Color.black.opacity(0.0), location: 1.0),
            ]),
            startPoint: .bottom,
            endPoint: .top
          )
          .blendMode(.destinationOut)  // punch transparency into the blur
        }
          .compositingGroup()  // required for destinationOut to work
      )

      Spacer()
    }
    .padding(20)
    }
    .animation(.easeInOut(duration: 0.2), value: isEditingNote)
    .postHogScreenView("Entry Editing")
  }

  @ToolbarContentBuilder
  private var sensorBarToolbarItems: some ToolbarContent {
    if controlsInBar && showsSensorBarControls && !isEditingNote && showButtons {
      if #available(iOS 26.0, *) {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
      }
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button {
          onOpenDrawingCanvas?(headerEditIndex)
        } label: {
          Label("Draw", systemImage: "scribble.variable")
        }
        .tint(.primary)

        if dayButtons.contains(.reminder) {
          Button {
            setShowReminderSheet(true)
          } label: {
            Label("Reminder", systemImage: hasReminder ? "alarm.waves.left.and.right.fill" : "alarm")
          }
          .tint(hasReminder ? .appAccent : .primary)
        }

        moodButton
        stickerButton

        if !isMockMode && hasEntryContent {
          Button(role: .destructive) {
            showDeleteConfirmation = true
          } label: {
            Label("Delete", systemImage: "trash")
          }
          .tint(.red)
        }
      }
    }
  }

// MARK: - Private Methods

private func refreshEntryState(for date: Date, preserveUserInput: Bool) {
  let resolvedEntry: DayEntry?
  if let selectedEntry, selectedEntry.matches(date: date) {
    resolvedEntry = selectedEntry
  } else {
    resolvedEntry = fetchEntry(for: date)
  }
  entry = resolvedEntry
  if !preserveUserInput {
    textContent = resolvedEntry?.body ?? ""
  }
}

private func fetchEntry(for date: Date) -> DayEntry? {
  let targetDateString = CalendarDate.from(date).dateString
  let predicate = #Predicate<DayEntry> { entry in
    entry.dateString == targetDateString
  }
  let descriptor = FetchDescriptor<DayEntry>(predicate: predicate)
  guard let results = try? modelContext.fetch(descriptor) else { return nil }
  return results.min(by: DayEntry.prefers)
}

/// Start the timer if needed
/// Note: Timer is no longer needed since we show "Tomorrow" for <= 1 day
/// instead of hours/minutes/seconds countdown
private func startTimerIfNeeded() {
  // Skip in mock mode
  guard !isMockMode else { return }

  // No real-time updates needed since we show "Tomorrow" for sub-day countdowns
  guard isFuture && needsRealTimeUpdates else { return }
  currentTime = Date()
  isTimerActive = true
}

/// Stop the timer
private func stopTimer() {
  isTimerActive = false
}

/// Check if we need real-time updates for the countdown text
/// Returns false since we show "Tomorrow" for <= 1 day (no hours/minutes/seconds)
private var needsRealTimeUpdates: Bool {
  guard let date else { return false }
  return CountdownHelper.needsRealTimeUpdates(from: Date(), to: date)
}

static func pageAfterSwap(_ neighbor: DayEntry.DrawingSlot, on displayedDay: CalendarDate?) -> Int? {
  neighbor.date == displayedDay ? neighbor.index : nil
}

private func swapDoodle(_ slot: DayEntry.DrawingSlot, with neighbor: DayEntry.DrawingSlot) async {
  do {
    try await slot.swap(with: neighbor, in: modelContext.container)
  } catch {
    if Self.pageAfterSwap(neighbor, on: displayedDay) != nil { entryChangeFailed = true }
    return
  }
  WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext)
  guard let page = Self.pageAfterSwap(neighbor, on: displayedDay) else { return }
  var transaction = Transaction()
  transaction.disablesAnimations = true
  withTransaction(transaction) {
    refreshEntryState(for: slot.date.displayDate, preserveUserInput: isEditingNote)
    swappedDrawing = slot.data
    carouselIndex = page
    pagerVersion += 1
  }
  Haptic.play()
}

private func deleteDoodle(_ slot: DayEntry.DrawingSlot) {
  guard !isMockMode else { return }
  do {
    try slot.deleteDoodle(in: modelContext.container)
  } catch {
    entryChangeFailed = true
    return
  }
  refreshEntryState(for: slot.date.displayDate, preserveUserInput: isEditingNote)

  // Keep the carousel index within the new page range.
  let remaining = self.entry?.doodleCount ?? 0
  let canAdd = self.entry?.canAddDoodle ?? true
  let newPageCount = remaining + (canAdd ? 1 : 0)
  if carouselIndex >= newPageCount {
    carouselIndex = max(0, newPageCount - 1)
  }

  WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext)
  Haptic.play()
}

private func deleteEntry() {
  // Skip in mock mode
  guard !isMockMode else { return }

  guard let entry else { return }

  do {
    try entry.deleteAllForSameDate(in: modelContext.container)
  } catch {
    entryChangeFailed = true
    return
  }

  // Remove any associated reminder
  if let date = date {
    // Use CalendarDate for timezone-agnostic date string
    let dateString = CalendarDate.from(date).dateString
    reminderManager.removeReminder(for: dateString)
  }

  textContent = ""
  self.entry = nil
  WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext)
}

/// Save note to mock store (tutorial mode)
func saveMockNote(text: String, for date: Date) {
  guard let mockStore = mockStore else { return }

  // Get existing entry or create new one
  if var existingEntry = mockStore.getEntry(for: date) {
    existingEntry.body = text
    mockStore.updateEntry(existingEntry)
  } else {
    let newEntry = MockDayEntry(date: date, body: text, drawingData: nil)
    mockStore.addEntry(newEntry)
  }
}

}

// MARK: - DoodleCardView

/// A single full-size doodle card. Renders a drawing when `isPlaceholder` is
/// false, otherwise a centered "tap to add a doodle" guide. Both states share
/// the same chrome (surface background, rounded clip, dynamic size) so the
/// placeholder is visually the same card as a filled one.
private struct DoodleCardView: View {
  let entry: DayEntry?
  let doodle: Doodle?
  let isPlaceholder: Bool
  let immediateAppear: Bool
  let size: CGFloat
  let tint: Color?
  let onTap: () -> Void

  var body: some View {
    // A page needs one view around its branches. The pager fades in a page again when its branch changes.
    ZStack {
      if isPlaceholder {
        VStack(spacing: 10) {
          Image(systemName: "plus")
            .font(.system(size: 28, weight: .light))
            .foregroundColor(.secondaryTextColor)
          Text("Tap to add a doodle")
            .font(.appSubheadline())
            .foregroundColor(.secondaryTextColor)
        }
        .frame(width: size, height: size)
      } else {
        FinishedDoodle(
          drawing: doodle?.drawingData, side: size, size: .card(Int(CANVAS_SIZE * 3)),
          color: tint ?? .appDrawingColor(forMonth: entry?.month), tint: tint
        ) {
          DrawingDisplayView(
            entry: entry,
            doodle: doodle,
            displaySize: size,
            animateDrawing: !immediateAppear,
            immediateAppear: immediateAppear,
            tint: tint
          )
        }
        .frame(width: size, height: size)
      }
    }
    .frame(width: size, height: size)
    .background(.appSurface)
    .clipShape(RoundedRectangle(cornerRadius: 20))
    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20))
    .animation(.springFkingSatifying, value: size)
    .onTapGesture { onTap() }
  }
}

// MARK: - WithoutTaps

private struct WithoutTaps: ViewModifier {
  let active: Bool

  func body(content: Content) -> some View { content.allowsHitTesting(!active) }
}

private extension AnyTransition {
  /// A view that leaves takes no more taps, because it would open its doodle under the new date.
  static var withoutTaps: AnyTransition {
    .modifier(active: WithoutTaps(active: true), identity: WithoutTaps(active: false))
  }
}

// MARK: - NoteDisplayButtonStyle

private struct NoteDisplayButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.4 : 1.0)
      .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
  }
}

// MARK: - Previews

#Preview("Real Mode") {
  EntryEditingView(
    date: Date(),
    onOpenDrawingCanvas: { index in print("Open canvas at \(index)") },
    onFocusChange: nil
  )
  .modelContainer(for: DayEntry.self, inMemory: true)
}
