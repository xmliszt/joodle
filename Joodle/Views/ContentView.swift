//
//  ContentView.swift
//  Joodle
//
//  Created by Li Yuxuan on 10/8/25.
//

import StoreKit
import SwiftData
import SwiftUI

struct ContentView: View {
  @Environment(\.modelContext) private var modelContext
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.userPreferences) private var userPreferences
  @Environment(\.cloudSyncManager) private var cloudSyncManager
  @Environment(\.layoutContext) private var layoutContext
  @Environment(\.layoutSpec) private var layoutSpec
  @Environment(\.requestReview) private var requestReview
  @State private var review = CalendarReview(manager: .shared)

  @Query private var entries: [DayEntry]
  @Query private var moods: [DayMood]
  @Query(SubscriptionManager.drawnDays) private var drawnDays: [DayEntry]
  @StateObject private var subscriptionManager = SubscriptionManager.shared

  /// Data provider for the grid (abstracts data source for shared JoodleGridInteractionView)
  @StateObject private var dataProvider = AppDataProvider()

  @Binding var calendarNavigation: CalendarNavigation?
  var setupPresented = false

  /// The auto-trace button is a Pro feature the user opts into: it shows only
  /// when the setting is on and the user has premium access.
  private var autoTraceButtonVisible: Bool {
    userPreferences.isAutoTraceEnabled && subscriptionManager.hasPremiumAccess
  }

  // --- GESTURE STATE ---
  // Tracks what the user is currently doing
  @State private var isScrubbing = false
  @State private var highlightedId: String?
  // --- END GESTURE STATE ---

  // --- MOVE DRAWING STATE ---
  /// Whether user is in "move drawing" mode
  @State private var isMovingDrawing = false
  /// Ripple animation trigger — increment to fire a new ripple
  @State private var rippleTrigger: Int = 0
  /// Screen-space origin for the ripple (set to screen center when entering move mode)
  @State private var rippleOrigin: CGPoint = .zero
  @State private var moveSource: DayEntry.DrawingSlot?
  private var moveSourceDate: Date? { moveSource?.date.displayDate }
  /// Target date selected by the user for the confirmation alert
  @State private var moveTargetDate: Date?
  /// Whether to show the move confirmation alert
  @State private var showMoveConfirmation = false
  // --- END MOVE DRAWING STATE ---

  @State private var yearGridViewSize: CGSize = .zero
  /// Entry panel frame in scene coordinates, from the split. On a
  /// side-by-side layout the floating canvas docks inside it.
  @State private var entryPanelFrame: CGRect?
  @State private var scrollProxy: ScrollViewProxy?
  @State private var showDrawingCanvas: Bool = false
  /// Which doodle slot the drawing canvas should edit / create. Set from the
  /// carousel card or placeholder tap before the canvas opens.
  @State private var editingDoodleIndex: Int = 0
  /// Flipped true to ask `DrawingCanvasView` to run its save flow (saving-state
  /// UI → persist) before collapsing. The canvas resets it once it begins.
  @State private var canvasSaveDismissTrigger: Bool = false
  @State private var afterDoodlePrompt: AfterDoodlePrompt?
  /// If `true`, the canvas is closing and `afterDoodlePrompt` is about to be set.
  @State private var afterDoodlePromptDue = false
  @State private var isNoteEditing: Bool = false
  @State private var noteEditingInitialText: String = ""
  @State private var noteEditingSaveHandler: ((String) -> Void)?
  /// Tracks whether the entry had a doodle when the drawing canvas was opened (for the after-doodle popup)
  @State private var entryHadDoodleOnCanvasOpen: Bool = false

  @State private var navigateToSettings = false
  @State private var showingShareSheet = false
  /// Index of the carousel page shown in the entry panel.
  @State private var displayedDoodleIndex = 0
  /// The day the mood sheet is open for.
  @State private var moodSheetDay: CalendarDate?
  /// Day whose mood picker a link asked for. It opens once nothing else is on the calendar.
  @State private var requestedMoodDay: CalendarDate?
  @State private var navigateToNotePromptSetting = false
  @State private var hideDynamicIslandView = false

  // --- CONVERSION FUNNEL STATE ---
  /// One-time post-trial comparison sheet (trial ended / claim offer expired)
  @State private var showPostTrialSheet = false
  /// Which post-trial copy variant the sheet shows
  @State private var postTrialOfferExpired = false
  @State private var trialInvitation: TrialInvitation?
  @State private var presenter = UUID()
  @State private var pendingTrace: TrialTraceRequest?
  @State private var openingTrace: TrialTraceRequest?
  @State private var displayedPostTrial = false
  @State private var entryModalPresented = false
  @State private var subscriptionChecked = false
  @ObservedObject private var launchModals = LaunchModalCoordinator.shared
  @ObservedObject private var grace = GracePeriodManager.shared
  @StateObject private var trialOfferManager = TrialOfferManager.shared
  // --- END CONVERSION FUNNEL STATE ---

  /// Shared camera-reference state. Consumed by DrawingCanvasView for the
  /// in-canvas preview / top-row controls, and by this view for the
  /// fullscreen blurred backdrop and the bottom shutter overlay.
  @StateObject private var cameraContext = CameraReferenceContext()

  /// Temporary edge-drag zoom control (JOO-147). When the user drags inward from
  /// the screen edge *opposite* their handedness preference, a second, identical
  /// zoom ruler is pulled out of that edge. `tempZoomReveal` tracks how far
  /// it has emerged — set live from the drag so it follows the finger — and
  /// `tempZoomCommitted` records whether a released drag came out far enough to
  /// stay. Both are in-the-moment view state only; they never touch the
  /// `cameraZoomSliderHandedness` preference and reset when live mode ends.
  @State private var tempZoomReveal: CGFloat = 0
  @State private var tempZoomCommitted: Bool = false

  /// Global frame of the expanded floating canvas container, published by
  /// `DynamicIslandExpandedView`; `.zero` while collapsed.
  @State private var canvasContainerFrame: CGRect = .zero

  /// Scene frame of the expanded canvas container, `.zero` while collapsed.
  /// Placed from the layout metrics and sized by the measured height: the
  /// published frame is measured mid-rotation against the old scene width.
  private var canvasFrame: CGRect {
    guard !canvasContainerFrame.isEmpty else { return .zero }
    let metrics = layoutSpec.canvasContainer(in: layoutContext, dockedTo: entryPanelFrame)
    let height = canvasContainerFrame.height
    let midY = metrics.expandedCenterY ?? metrics.topOffset + height / 2
    return CGRect(
      x: metrics.expandedCenterX - metrics.expandedWidth / 2, y: midY - height / 2,
      width: metrics.expandedWidth, height: height)
  }

  /// Transient override for the auto-trace button's corner. `nil` follows the
  /// handedness preference; a press dragged across the screen flips it to the
  /// opposite corner for the session. Reset when a new reference photo appears,
  /// so the button always returns to the handedness side (JOO relocate spec).
  @State private var autoTraceCornerOverride: AutoTraceButton.Corner?

  private var headerHeight: CGFloat { layoutSpec.headerHeight }

  /// Room each side-by-side panel keeps above its content for the status bar
  /// it runs under.
  private var splitPanelTopInset: CGFloat {
    layoutSpec.splitAxis == .horizontal ? layoutContext.safeArea.top : 0
  }

  private var showsSensorBarControls: Bool {
    layoutSpec.controlsInSensorBar && !showDrawingCanvas && !isMovingDrawing && !isNoteEditing && moodSheetDay == nil
      && afterDoodlePrompt == nil
  }

  // MARK: Computed

  private var currentHighlightedItem: DateItem? {
    highlightedId.flatMap { dataProvider.getItem(from: $0) }
  }

  private var currentHighlightedEntry: DayEntry? {
    guard let date = currentHighlightedItem?.date else { return nil }
    return DayEntry.preferredEntry(for: date, in: entries)
  }

  private var selectedDayEntries: [DayEntry] {
    guard let date = dataProvider.selectedDateItem?.date else { return [] }
    return DayEntry.entries(for: date, in: entries)
  }

  private var selectedEntry: DayEntry? {
    selectedDayEntries.min(by: DayEntry.prefers)
  }

  /// The doodle the day panel shows, the first one while it shows the "+" page.
  private var displayedDoodle: Doodle? {
    let doodles = selectedEntry?.doodles ?? []
    return doodles.indices.contains(displayedDoodleIndex) ? doodles[displayedDoodleIndex] : doodles.first
  }

  private var isBottomViewVisible: Bool {
    dataProvider.selectedDateItem != nil
  }

  /// The scrollable year grid. Extracted from `body` to keep the main view
  /// expression within the Swift type-checker's complexity budget.
  private func yearGridScrollView(geometry: GeometryProxy, calendarMoods: CalendarMoods) -> some View {
    ScrollViewReader { scrollProxy in
      ScrollView(showsIndicators: false) {
        // Add spacer at top to account for header overlay
        Spacer()
          .frame(height: headerHeight + layoutSpec.gridTopPadding)
          .id("topSpacer")

        JoodleGridInteractionView(
          dataProvider: dataProvider,
          entries: entries,
          geometry: geometry,
          isScrubbing: $isScrubbing,
          highlightedId: highlightedId,
          callbacks: createGridCallbacks(geometry: geometry, scrollProxy: scrollProxy),
          minimumPressDuration: 0.3,
          allowsHitTesting: true,
          overlayContent: nil,
          isInMoveMode: isMovingDrawing,
          moveSourceDateString: isMovingDrawing ? moveSourceDateString : nil,
          calendarMoods: calendarMoods
        )
      }
      .initialGridPosition(for: dataProvider.selectedYear, review: review)
      .onChange(of: DayEntry.duplicatesToMerge(
        selectedDayEntries, editing: showDrawingCanvas || isNoteEditing || afterDoodlePrompt != nil
      ), initial: true) { _, matches in
        if DayEntry.mergeSelectedDuplicates(matches, in: modelContext) {
          WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext)
        }
      }
      .onChange(of: dataProvider.selectedYear) {
        // Don't clear selection in move mode — user is browsing years for a target
        if !isMovingDrawing {
          dataProvider.clearSelection()
        }

        DispatchQueue.main.async {
          scrollToTodayOrTop(scrollProxy: scrollProxy)
        }
      }
      .onChange(of: geometry.size) { _, newSize in
        yearGridViewSize = newSize
      }
      .onAppear {
        yearGridViewSize = geometry.size
        self.scrollProxy = scrollProxy

        DispatchQueue.main.async {
          guard moveSource == nil, calendarNavigation == nil, !showDrawingCanvas else { return }
          let item = dataProvider.gridItemOnAppear(preparedTrace: pendingTrace ?? openingTrace)
          if let item, let row = dataProvider.gridRow(for: item.id) {
            scrollProxy.scrollTo(row, anchor: layoutSpec.splitIsResizable ? .center : selectedRowAnchor)
          } else {
            scrollProxy.scrollTo("topSpacer", anchor: .top)
          }
        }
      }
      .scrollDisabled(isScrubbing)
    }
  }

  /// Temporary edge-drag zoom control (JOO-147). Rendered on the edge *opposite*
  /// the user's handedness preference. A thin invisible grab strip on that edge
  /// tracks an inward drag into `tempZoomReveal`, which grows a second,
  /// identical zoom ruler out of the edge in real time; releasing past the
  /// halfway point commits it (it stays out and takes over its own zoom drag),
  /// otherwise it retracts. Both rulers drive the same live zoom and the
  /// handedness preference is never written. Broken out of `body` so the main
  /// view expression stays within the SwiftUI type-checker's complexity budget.
  /// Which edge zoom ruler the temporary control is currently mirroring. Live
  /// camera and reference-photo adjustment are mutually exclusive and each own a
  /// separate zoom value, so the token both gates visibility (`.inactive` hides
  /// the control) and, on any change, resets the in-the-moment reveal — switching
  /// contexts starts a fresh pull rather than carrying a committed ruler over.
  private enum TempZoomContext: Equatable {
    case inactive
    case liveCamera
    case referencePhoto
  }

  @ViewBuilder
  private func temporaryZoomSliderOverlay(
    context: TempZoomContext,
    defaultEdge: HorizontalEdge,
    zoomFactor: CGFloat,
    range: ClosedRange<CGFloat>,
    keyFactors: [CGFloat],
    onChange: @escaping (CGFloat) -> Void
  ) -> some View {
    let isShowing = context != .inactive
    let tempEdge: HorizontalEdge = defaultEdge == .trailing ? .leading : .trailing
    // Inward drag distance (points) for the ruler to fully emerge.
    let pullDistance: CGFloat = 120
    // Feature tip that teaches this pull. Its copy names the edge to drag from,
    // so there's one anchor per edge and only the live one is registered. Scoped
    // to the reference-photo pass: live camera has its own single zoom tip.
    let tipAnchorID = tempEdge == .leading
      ? FeatureTipDefinitions.AnchorID.photoEdgeZoomLeading
      : FeatureTipDefinitions.AnchorID.photoEdgeZoomTrailing

    Group {
      // The temporary ruler. It stays parked at the edge and `reveal` grows its
      // silhouette out of it, so the panel forms under the finger rather than
      // sliding in from off-screen — see `EdgeMorphGeometry` for why a part-way
      // panel has to be reshaped rather than translated.
      HStack(spacing: 0) {
        if tempEdge == .leading {
          CameraZoomSlider(
            zoomFactor: zoomFactor,
            range: range,
            keyFactors: keyFactors,
            edge: .leading,
            reveal: tempZoomReveal,
            onChange: onChange
          )
        }
        Spacer(minLength: 0)
        if tempEdge == .trailing {
          CameraZoomSlider(
            zoomFactor: zoomFactor,
            range: range,
            keyFactors: keyFactors,
            edge: .trailing,
            reveal: tempZoomReveal,
            onChange: onChange
          )
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
      .padding(.bottom, layoutSpec.edgeControlBottomInset)
      .ignoresSafeArea(edges: layoutSpec.edgeControlUnsafeEdges)
      .opacity(isShowing && tempZoomReveal > 0.001 ? 1 : 0)
      // The emerged ruler owns its own zoom drag only once committed; until
      // then the grab strip below is what tracks the pull, so the reveal
      // gesture and the ruler's zoom gesture never fight.
      .allowsHitTesting(isShowing && tempZoomCommitted)

      // Invisible edge grab band on the non-default edge, hosting a UIKit
      // recognizer that claims the touch on touch-down (a pure SwiftUI
      // DragGesture at the very edge loses it to the system's edge pan, and a
      // UIScreenEdgePanGestureRecognizer withholds `.began` long enough that the
      // panel visibly lags the finger). The band is parked at the edge by the
      // outer frame and only intercepts while uncommitted, so the emerged ruler
      // takes over its own zoom drag after.
      // The band is bounded to the ruler's own vertical region (bottom-anchored,
      // ruler-height) rather than the full edge (JOO-157): the recognizer only
      // sees touches that hit-test into its host view, so a drag-in above the
      // ruler is ignored.
      ScreenEdgePanCatcher(
        edge: tempEdge,
        onChanged: { inward in
          // Elastic past full emergence: the panel keeps stretching inward under
          // the finger with `UIScrollView`'s resistance curve, so pulling harder
          // gives progressively less and never runs away.
          tempZoomReveal = EdgeDragReveal.elasticReveal(
            inwardTranslation: inward,
            pullDistance: pullDistance,
            panelWidth: CameraZoomSlider.panelWidth)
        },
        onEnded: { inward in
          let reveal = EdgeDragReveal.revealFraction(
            inwardTranslation: inward, pullDistance: pullDistance)
          let commit = EdgeDragReveal.shouldCommit(reveal: reveal)
          // Spring, not an ease: a stretched membrane should settle like one. The
          // committing spring is lightly underdamped so it recoils past flush and
          // back — now safe to do, because a reveal past 1 renders as a stretch
          // instead of tearing the panel off the edge. Retracting stays damped:
          // an overshoot there would only push the panel further off-screen.
          let settle: Animation = commit
            ? .spring(response: 0.34, dampingFraction: 0.72)
            : .spring(response: 0.28, dampingFraction: 0.92)
          withAnimation(settle) {
            tempZoomReveal = commit ? 1 : 0
            tempZoomCommitted = commit
          }
          if commit {
            Haptic.play()
            // The pull is what resolves the tip — the grab band is a separate
            // recognizer, so the anchor view itself never sees the touch.
            FeatureTipManager.shared.markSeen(anchorID: tipAnchorID)
          }
        }
      )
      .frame(width: 44, height: CameraZoomSlider.tabHeight)
      .frame(maxWidth: .infinity, maxHeight: .infinity,
             alignment: tempEdge == .leading ? .bottomLeading : .bottomTrailing)
      .padding(.bottom, layoutSpec.edgeControlBottomInset)
      .ignoresSafeArea(edges: layoutSpec.edgeControlUnsafeEdges)
      .allowsHitTesting(isShowing && !tempZoomCommitted)

      // Anchor for the pull tip. It mirrors where the ruler emerges — flush
      // against the edge, same height — so the bubble points at the spot to drag
      // from, instead of at the screen-tall grab band above (whose frame would
      // put the bubble off the bottom of the screen).
      //
      // `.featureTip` goes on the *sized* view, before the frame that expands it
      // to fill the screen: the modifier reports the frame of whatever it is
      // attached to, so attaching it after the expansion registers a
      // full-screen, safe-area-ignoring rect. That makes the overlay's
      // above/below math read a negative `spaceAbove`/`spaceBelow` and park the
      // bubble off the top of the screen, clipped by the notch (JOO-148 review).
      Color.clear
        .frame(width: 48, height: 275)
        .featureTip(
          tipAnchorID,
          isEnabled: context == .referencePhoto && !tempZoomCommitted,
          resolution: .none)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: tempEdge == .leading ? .bottomLeading : .bottomTrailing)
        .padding(.bottom, layoutSpec.edgeControlBottomInset)
        .ignoresSafeArea(edges: layoutSpec.edgeControlUnsafeEdges)
        .allowsHitTesting(false)
    }
    // In-the-moment only: clear the temporary control whenever the active zoom
    // context changes — the ruler goes away (capture, cancel, the system Camera
    // Control overlay), or the user moves between live camera and photo-adjust.
    // Never writes the handedness preference.
    .onChange(of: context) { _, _ in
      if tempZoomReveal != 0 || tempZoomCommitted {
        tempZoomReveal = 0
        tempZoomCommitted = false
      }
    }
  }

  private var calendarContent: some View {
    // Built once here, because every scrub step renders this view again.
    let calendarMoods = CalendarMoods(allMoodsByDate: DayMood.moodsByDate(moods), isMovingDrawing: isMovingDrawing)
    return ZStack {
      GeometryReader { geometry in
        ZStack(alignment: .top) {
          ResizableSplitView(
            top: {
              // The grid's own geometry: on a side-by-side split its column is
              // narrower than the scene, and spacing and hit testing must
              // follow the column, not the screen.
              GeometryReader { gridGeometry in
                ZStack {
                  // Backdrop background color to cover the top handle area
                  Color(UIColor.systemBackground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                  // Time-passing water backdrop (hide when bottom view is visible or disabled in settings)
                  // Joodle Pro feature — free users never see it, even if the preference
                  // was switched on while it was free.
                  if userPreferences.enableTimeBackdrop && subscriptionManager.hasPremiumAccess {
                    LiquidMetaballBackdropView()
                  }

                  // Full-screen scrollable year grid with time-passing backdrop
                  yearGridScrollView(geometry: gridGeometry, calendarMoods: calendarMoods)
                    .clipped()
                    .padding(.top, splitPanelTopInset)
                }
              }
            },
            bottom: {
              MoodViewReader(calendarMoods: calendarMoods, delayFrames: 4) { moodsByDate in
                EntryEditingView(
                  date: dataProvider.selectedDateItem?.date,
                  entry: selectedEntry,
                  onOpenDrawingCanvas: { index in
                    Haptic.play()
                    editingDoodleIndex = index
                    // Track if entry already has doodle before opening canvas
                    entryHadDoodleOnCanvasOpen = selectedEntry?.drawingData != nil
                    showDrawingCanvas = true
                  },
                  onFocusChange: { isFocused in
                    guard isFocused, let selectedDateItem = dataProvider.selectedDateItem, let scrollProxy else { return }

                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                      scrollToRelevantDate(
                        itemId: selectedDateItem.id, scrollProxy: scrollProxy, anchor: .center)
                    }
                  },
                  onEntryModalChange: { entryModalPresented = $0 },
                  onNoteEditRequested: { initialText, onSave in
                    noteEditingInitialText = initialText
                    noteEditingSaveHandler = onSave
                    isNoteEditing = true
                  },
                  onNoteEditDismissed: {
                    noteEditingSaveHandler = nil
                    isNoteEditing = false
                  },
                  onMoveDrawingRequested: { index in
                    enterMoveDrawingMode(doodleIndex: index)
                  },
                  onDisplayedDoodleChange: { displayedDoodleIndex = $0 },
                  onMoodRequested: { moodSheetDay = dataProvider.selectedDateItem.map { .from($0.date) } },
                  moodStyle: MoodDayStyle(day: dataProvider.selectedDateItem?.date, moodsByDate: moodsByDate),
                  showsSensorBarControls: showsSensorBarControls
                )
              }
              .padding(.top, splitPanelTopInset)
              .background(Color.backgroundColor)
            },
            hasBottomView: dataProvider.selectedDateItem != nil,
            seam: {
              MoodViewReader(calendarMoods: calendarMoods, delayFrames: 3) {
                CalendarMoods.seamColor(for: dataProvider.selectedDateItem?.date, moodsByDate: $0)
              }
            },
            onBottomDismissed: {
              // Delay clearing selection so the scroll-to-center animation can play out
              // before the re-render caused by selection change interrupts it
              DispatchQueue.main.async {
                dataProvider.clearSelection()
              }
            },
            onPrimarySizeChange: { _ in
              // The grid's GeometryReader tracks its size; here we only
              // re-center the selection once the split has settled.
              guard let selectedDateItem = dataProvider.selectedDateItem, let scrollProxy else { return }
              scrollToRelevantDate(
                itemId: selectedDateItem.id, scrollProxy: scrollProxy, anchor: .center)
            }
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          // Side by side, both panels and the seam run to the top edge, under
          // the status bar; the navigation bar kept for the sensor bar also
          // adds a top inset to skip.
          .ignoresSafeArea(
            .container,
            edges: layoutSpec.controlsInSensorBar || layoutSpec.splitAxis == .horizontal ? [.top, .bottom] : .bottom)

          // Floating header with blur backdrop
          MoodViewReader(calendarMoods: calendarMoods, delayFrames: 3) { moodsByDate in
            HeaderView(
              highlightedEntry: currentHighlightedEntry,
              geometry: geometry,
              highlightedItem: currentHighlightedItem,
              selectedYear: Binding(
                get: { dataProvider.selectedYear },
                set: { dataProvider.selectedYear = $0 }
              ),
              onSettingsAction: {
                UIApplication.shared.hideKeyboard()
                navigateToSettings = true
              },
              onShareAction: openShareSheet,
              isInMoveMode: isMovingDrawing,
              showsButtons: !layoutSpec.controlsInSensorBar,
              showsMoodTip: quietCalendar && launchModals.owner == nil,
              moodStyle: MoodDayStyle(day: currentHighlightedItem?.date, moodsByDate: moodsByDate)
            )
          }
          // On a side-by-side split the header belongs to the grid column, and
          // follows the column's rounded trailing corner so the panel reads
          // the same at the top as at the bottom.
          .frame(
            width: layoutSpec.splitAxis == .horizontal && yearGridViewSize.width > 0
              ? yearGridViewSize.width : nil)
          .clipShape(
            UnevenRoundedRectangle(
              topTrailingRadius: layoutSpec.splitAxis == .horizontal
                ? layoutSpec.splitPanelCornerRadii(in: layoutContext).topTrailing : 0,
              style: .continuous))
          .frame(maxWidth: .infinity, alignment: .leading)
          // The grid runs under the sensor bar's top inset; without this the clip
          // starts the header below it, and rows show above the year.
          .ignoresSafeArea(.container, edges: layoutSpec.controlsInSensorBar ? .top : [])

        }
      }
      .ignoresSafeArea(.all, edges: .bottom)
      // Navigate to setting view
      .navigationDestination(isPresented: settingsPresentation(split: false)) {
        SettingsView(navigateToNotePromptSetting: $navigateToNotePromptSetting)
          .environment(\.trialTraceTarget, traceTarget)
          .environment(\.trialTraceRequest, $pendingTrace)
      }
      .fullScreenCover(isPresented: settingsPresentation(split: true)) {
        SettingsSplitView(navigateToNotePromptSetting: $navigateToNotePromptSetting)
      }
      .navigationTitle("Home")
      // On the Duo the system lays the navigation bar out down the sensor bar,
      // so it stays visible there and carries the controls as toolbar items.
      .toolbar(layoutSpec.controlsInSensorBar ? .visible : .hidden, for: .navigationBar)
      .navigationBarTitleDisplayMode(.inline)
      .removingNavigationBarTitle()
      .toolbar { sensorBarToolbarItems }
      .sheet(isPresented: $showingShareSheet) {
        Group {
          if let date = dataProvider.selectedDateItem?.date, shareableSelectedEntry != nil || DayMood.showsMood(on: .from(date), in: modelContext) {
            ShareCardSelectorView(entry: shareableSelectedEntry?.entryForSharingDoodle(at: displayedDoodleIndex), date: date)
          } else {
            ShareCardSelectorView(year: dataProvider.selectedYear)
          }
        }
        .sheetBesideSensorBar(colorScheme: colorScheme)
      }
      .onChange(of: navigateToSettings) { _, newValue in
        // If setting presented, hide dynamic island view
        if newValue == true {
          hideDynamicIslandView = true
        }
        // If setting dismissed, show dynamic island view after a short delay
        else {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            hideDynamicIslandView = false
          }
        }
      }

      // Floating drawing canvas — same component on every device. On DI
      // devices it tucks behind the cutout when collapsed; on notch / other
      // devices it sits just below the top safe area as a floating panel.
      if dataProvider.selectedDateItem != nil {
        // Whether a backdrop tap may close the canvas. It may only when the
        // backdrop really is empty: the moment a reference photo or the live
        // camera is up, the area around the container belongs to their own
        // controls — the edge zoom ruler, the rotation ring,
        // the shutter — and reaching for one of those with the canvas closing
        // under you is the worse failure. With a bare backdrop there's nothing
        // down there to reach for, so the shortcut costs nothing.
        let canTapBackdropToDismiss = cameraContext.backdropImage == nil
          && cameraContext.mode != .live
        DynamicIslandExpandedView(
          isExpanded: $showDrawingCanvas,
          content: {
            DrawingCanvasView(
              date: dataProvider.selectedDateItem!.date,
              entry: selectedEntry,
              doodleIndex: editingDoodleIndex,
              traceTarget: traceTarget,
              currentTraceTarget: { traceTarget },
              openingTrace: $openingTrace,
              // Called by the canvas only after its save flow completes, so the
              // collapse animation runs against an already-persisted entry.
              onDismiss: {
                performDrawingCanvasDismiss()
              },
              isShowing: showDrawingCanvas,
              saveDismissTrigger: $canvasSaveDismissTrigger,
              onDoodleSaved: {
                if showDrawingCanvas && !reviewBlocked { review.doodleSaved() }
              }
            )
            .environmentObject(cameraContext)
          },
          // Hide floating canvas view when navigating to settings
          hidden: hideDynamicIslandView,
          // Save + dismiss, driven only by the canvas's own checkmark button.
          onDismiss: {
            requestCanvasSaveAndDismiss()
          },
          // Either way the tap is absorbed by the container, so it can never
          // fall through to the grid behind.
          dismissOnTapOutside: canTapBackdropToDismiss,
          // Only worth watching while the shortcut is off — that's when a tap
          // there does nothing, and someone repeating it is reaching for the
          // dismissal it used to give them. Point them at the checkmark instead.
          onBackdropTap: canTapBackdropToDismiss
            ? nil
            : {
              FeatureTipManager.shared.registerMissedTap(
                nudging: FeatureTipDefinitions.TipID.canvasFinish)
            }
        )
        // Keyed by date only — NOT the doodle slot. Keeping the view identity
        // stable across slot switches lets the Dynamic Island expand animation
        // play; the canvas reloads the correct slot via its onChange(of: isShowing)
        // → loadExistingDrawing(), which reads the current doodleIndex.
        .id("DynamicIslandExpandedView-\(dataProvider.selectedDateItem?.id ?? "none")")
        .environment(\.canvasDockFrame, entryPanelFrame)
      }

      // Note editing popup — shown when user taps the note area in EntryEditingView
      if isNoteEditing, let saveHandler = noteEditingSaveHandler {
        NoteEditingPopupView(
          initialText: noteEditingInitialText,
          onSave: saveHandler,
          onDismiss: { isNoteEditing = false }
        )
        .zIndex(100)
      }

      // After-doodle popup - asks for the day's mood and note after its first doodle
      if let afterDoodlePrompt {
        AfterDoodlePopupView(
          prompt: afterDoodlePrompt,
          doodle: DayEntry.preferredEntry(for: afterDoodlePrompt.day.displayDate, in: entries)?.doodles.first,
          onSave: { mood, note in
            let entry = DayEntry.preferredEntry(for: afterDoodlePrompt.day.displayDate, in: entries)
            guard afterDoodlePrompt.save(mood: mood, note: note, entry: entry, in: modelContext) else { return false }
            WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext)
            return true
          },
          onDismiss: { self.afterDoodlePrompt = nil },
          onNavigateToSettings: {
            // Navigate to Customization settings and scroll to note prompt setting
            navigateToNotePromptSetting = true
            navigateToSettings = true
          }
        )
        .zIndex(100)
      }

      // Move drawing mode — animated gradient border (non-interactive)
      if isMovingDrawing {
        MoveDrawingGradientBorder()
          .modifier(RippleEffect(at: rippleOrigin, trigger: rippleTrigger))
          .ignoresSafeArea()
          .allowsHitTesting(false)
          .zIndex(50)
          .transition(.opacity)
      }

      // Camera reference mode — bottom shutter overlay (all devices).
      VStack {
        Spacer()
        ShutterButton(style: .glass) {
          Task { await cameraContext.capture() }
        }
        .disabled(cameraContext.isShutterCycling || cameraContext.isCapturing)
        .padding(.bottom, layoutSpec.shutterBottomInset)
        // Under the canvas, which sits off the scene's middle on a fold or in a dock.
        .offset(x: canvasFrame.isEmpty ? 0 : canvasFrame.midX - layoutContext.size.width / 2)
      }
      .frame(maxWidth: .infinity)
      .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
      // Hidden while the iPhone 16 Camera Control system overlay is up — the
      // system shows its own controls, so the app hides its on-screen UI.
      .opacity(cameraContext.mode == .live && !cameraContext.systemControlsActive ? 1 : 0)
      .allowsHitTesting(cameraContext.mode == .live && !cameraContext.systemControlsActive)
      .animation(.easeInOut(duration: 0.2), value: cameraContext.mode == .live)
      .animation(.easeInOut(duration: 0.2), value: cameraContext.systemControlsActive)

      // Hardware shutter: volume buttons (all devices) and the iPhone 16 Camera
      // Control click trigger a capture while live.
      CameraCaptureEventView(isEnabled: cameraContext.mode == .live) {
        Task { await cameraContext.capture() }
      }
      .allowsHitTesting(false)
      .frame(width: 0, height: 0)

      // Camera zoom slider — hugs the content's edge (side per handedness),
      // anchored 100pt above the bottom so it sits below the floating canvas and
      // above the shutter. It slides in/out from the edge, and stays hidden
      // while the iPhone 16 Camera Control system overlay is up so the two
      // don't compete.
      let zoomCaps = cameraContext.zoomCapabilities
      let zoomSliderEdge: HorizontalEdge =
        userPreferences.cameraZoomSliderHandedness == .right ? .trailing : .leading
      let showZoomSlider = cameraContext.mode == .live
        && !cameraContext.systemControlsActive
        && zoomCaps.minDisplayZoom < zoomCaps.maxDisplayZoom
      HStack(spacing: 0) {
        if zoomSliderEdge == .leading {
          CameraZoomSlider(
            zoomFactor: cameraContext.displayZoomFactor,
            range: zoomCaps.minDisplayZoom...max(zoomCaps.minDisplayZoom, zoomCaps.maxDisplayZoom),
            keyFactors: zoomCaps.keyZoomFactors,
            edge: .leading,
            reveal: showZoomSlider ? 1 : 0,
            onChange: { cameraContext.setZoom($0) }
          )
          // The tip anchors on the ruler itself, not the full-screen HStack, so
          // the bubble sits right against it. Only one of the two edge branches
          // renders, so the anchor is never registered twice.
          .featureTip(
            FeatureTipDefinitions.AnchorID.cameraZoomRuler,
            isEnabled: showZoomSlider, resolution: .touch)
        }
        Spacer(minLength: 0)
        if zoomSliderEdge == .trailing {
          CameraZoomSlider(
            zoomFactor: cameraContext.displayZoomFactor,
            range: zoomCaps.minDisplayZoom...max(zoomCaps.minDisplayZoom, zoomCaps.maxDisplayZoom),
            keyFactors: zoomCaps.keyZoomFactors,
            edge: .trailing,
            reveal: showZoomSlider ? 1 : 0,
            onChange: { cameraContext.setZoom($0) }
          )
          .featureTip(
            FeatureTipDefinitions.AnchorID.cameraZoomRuler,
            isEnabled: showZoomSlider, resolution: .touch)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
      .padding(.bottom, layoutSpec.edgeControlBottomInset)
      .ignoresSafeArea(edges: layoutSpec.edgeControlUnsafeEdges)
      .opacity(showZoomSlider ? 1 : 0)
      .allowsHitTesting(showZoomSlider)
      // The panel grows out of the edge rather than sliding in from off-screen,
      // so it enters the same way the edge-pull ruler does. A bounce is fine now
      // — the silhouette renders an overshoot past full as a stretch, where the
      // old fixed shape would have been pulled off the edge and broken the morph.
      .animation(.spring(response: 0.32, dampingFraction: 0.74), value: showZoomSlider)

      // Temporary edge-drag zoom control (JOO-147) — on the NON-default edge.
      // Dragging inward from the opposite screen edge pulls a second, identical
      // zoom ruler out of that edge at the rate of the finger, so the user can
      // reach whichever side is convenient right now without changing their
      // handedness preference. Both rulers coexist and drive the same zoom.
      // Serves whichever edge ruler is currently up: the live-camera zoom, or
      // the reference-photo scale once a tracing photo is in the canvas (these
      // two are mutually exclusive). Extracted into its own builder so
      // ContentView.body stays within the SwiftUI type-checker's complexity budget.
      let showPhotoZoom = cameraContext.backdropImage != nil
        && showDrawingCanvas
        && !hideDynamicIslandView
        && cameraContext.mode != .live
      let tempZoomContext: TempZoomContext = showZoomSlider
        ? .liveCamera
        : (showPhotoZoom ? .referencePhoto : .inactive)
      temporaryZoomSliderOverlay(
        context: tempZoomContext,
        defaultEdge: zoomSliderEdge,
        zoomFactor: tempZoomContext == .referencePhoto
          ? cameraContext.backdropZoom
          : cameraContext.displayZoomFactor,
        range: tempZoomContext == .referencePhoto
          ? CameraReferenceContext.photoZoomRange
          : zoomCaps.minDisplayZoom...max(zoomCaps.minDisplayZoom, zoomCaps.maxDisplayZoom),
        keyFactors: tempZoomContext == .referencePhoto
          ? CameraReferenceContext.photoZoomKeyFactors
          : zoomCaps.keyZoomFactors,
        onChange: { newValue in
          if tempZoomContext == .referencePhoto {
            cameraContext.setBackdropZoom(newValue)
          } else {
            cameraContext.setZoom(newValue)
          }
        }
      )

      // Reference-photo adjustment controls — shown once a tracing photo has
      // been captured/imported (idle mode with a backdrop). They let the user
      // zoom (the same edge ruler as the live camera), translate (2-axis pad)
      // and rotate (arc) the reference to line it up for tracing. Grouped so the
      // two overlays count as a single child of the root ZStack.
      Group {
      let showPhotoAdjust = cameraContext.backdropImage != nil
        && showDrawingCanvas
        && !hideDynamicIslandView
        && cameraContext.mode != .live

      // Photo-zoom slider — reuses the camera zoom ruler at the handedness edge,
      // driving the reference-photo scale instead of the live optical zoom.
      HStack(spacing: 0) {
        if zoomSliderEdge == .leading {
          CameraZoomSlider(
            zoomFactor: cameraContext.backdropZoom,
            range: CameraReferenceContext.photoZoomRange,
            keyFactors: CameraReferenceContext.photoZoomKeyFactors,
            edge: .leading,
            reveal: showPhotoAdjust ? 1 : 0,
            onChange: { cameraContext.setBackdropZoom($0) }
          )
          // Step 1 of the photo-adjust tip sequence.
          .featureTip(
            FeatureTipDefinitions.AnchorID.photoZoomRuler,
            isEnabled: showPhotoAdjust, resolution: .touch)
        }
        Spacer(minLength: 0)
        if zoomSliderEdge == .trailing {
          CameraZoomSlider(
            zoomFactor: cameraContext.backdropZoom,
            range: CameraReferenceContext.photoZoomRange,
            keyFactors: CameraReferenceContext.photoZoomKeyFactors,
            edge: .trailing,
            reveal: showPhotoAdjust ? 1 : 0,
            onChange: { cameraContext.setBackdropZoom($0) }
          )
          .featureTip(
            FeatureTipDefinitions.AnchorID.photoZoomRuler,
            isEnabled: showPhotoAdjust, resolution: .touch)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
      .padding(.bottom, layoutSpec.edgeControlBottomInset)
      .ignoresSafeArea(edges: layoutSpec.edgeControlUnsafeEdges)
      .opacity(showPhotoAdjust ? 1 : 0)
      .allowsHitTesting(showPhotoAdjust)
      // Same emergence as the live-camera ruler above.
      .animation(.spring(response: 0.32, dampingFraction: 0.74), value: showPhotoAdjust)

      // Rotation ring around the whole canvas container. Hollow, so the
      // container inside it keeps every touch.
      let ringRadius = layoutSpec.canvasContainer(in: layoutContext, dockedTo: entryPanelFrame)
        .cornerRadii.maxRadius
      PhotoRotationDial(
        rotation: cameraContext.backdropRotation,
        onRotationChange: { cameraContext.setBackdropRotation($0) },
        onReset: { cameraContext.levelAndRecenterBackdrop() },
        innerSize: canvasFrame.size,
        innerCornerRadius: ringRadius
      )
      .featureTip(
        FeatureTipDefinitions.AnchorID.photoRotationBelt,
        isEnabled: showPhotoAdjust, resolution: .touch)
      .position(x: canvasFrame.midX, y: canvasFrame.midY)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .ignoresSafeArea()
      .opacity(showPhotoAdjust && !canvasFrame.isEmpty ? 1 : 0)
      .allowsHitTesting(showPhotoAdjust && !canvasFrame.isEmpty)
      .animation(.easeInOut(duration: 0.25), value: showPhotoAdjust)

      // Auto-trace: a standalone Liquid Glass button docked in the handedness
      // corner. Tap traces at the default detail; long-press blooms a fan of
      // three detail levels to swipe through; a press dragged across the screen
      // flings it to the opposite corner for the session. Seated so its center
      // sits at the screen's corner-arc center — concentric with the rounded
      // corner it hugs, and thus equidistant from the two edges. Floored well
      // above any display radius (iPhone X ≈ 39pt, Pro models 55–62pt) because a
      // stationary touch that starts near the home indicator is held back by
      // the system for ~0.8s before the app sees it — at the raw radius the
      // button's lower half sat in that zone and every press and long-press
      // felt laggy. The same floor applies to both axes, so it stays
      // equidistant.
      GeometryReader { geo in
        let handednessCorner: AutoTraceButton.Corner =
          userPreferences.cameraZoomSliderHandedness == .right ? .bottomTrailing : .bottomLeading
        let resolvedCorner = autoTraceCornerOverride ?? handednessCorner
        let huggedCornerRadius = resolvedCorner == .bottomTrailing
          ? layoutContext.safeRegionCornerRadii.bottomTrailing
          : layoutContext.safeRegionCornerRadii.bottomLeading
        let inset = max(huggedCornerRadius, layoutSpec.cornerButtonMinInset)
        let safeTrailingX = geo.size.width - layoutContext.safeArea.trailing
        AutoTraceButton(
          corner: resolvedCorner,
          activeDetail: $cameraContext.autoTraceDetail,
          isTracing: cameraContext.isAutoTracing,
          onTrace: { level in cameraContext.requestAutoTrace(detail: level) },
          onRelocate: { newCorner in autoTraceCornerOverride = newCorner },
          // Hide the showing stage for the whole press so the bubble never sits
          // over the fan buttons (or swaps in the next stage's bubble over the
          // same spot); the stage resolves and the next surfaces only on release.
          // `.none` below keeps the anchor reporting its frame without adding its
          // own dismiss gesture, so this is the single resolution path.
          onPressBegan: {
            FeatureTipManager.shared.beginInteraction(
              anchorID: FeatureTipDefinitions.AnchorID.autoTrace)
          },
          onPressEnded: {
            FeatureTipManager.shared.endInteraction(
              anchorID: FeatureTipDefinitions.AnchorID.autoTrace)
          },
          screenWidth: geo.size.width
        )
        // Three-stage discovery sequence (tap → change detail → relocate),
        // resolved one stage per press via the begin/end callbacks above.
        // Registered only while the button is actually visible so the bubble
        // never points at a hidden control.
        .featureTip(
          FeatureTipDefinitions.AnchorID.autoTrace,
          isEnabled: showPhotoAdjust && autoTraceButtonVisible,
          resolution: .none)
        .position(
          x: resolvedCorner == .bottomTrailing
            ? safeTrailingX - inset : layoutContext.safeArea.leading + inset,
          y: geo.size.height - inset
        )
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: resolvedCorner)
      }
      .ignoresSafeArea()
      // Only Pro users who turned auto-trace on ever see the button.
      .opacity(showPhotoAdjust && autoTraceButtonVisible ? 1 : 0)
      .allowsHitTesting(showPhotoAdjust && autoTraceButtonVisible)
      .animation(.easeInOut(duration: 0.25), value: showPhotoAdjust)
      }

      // Move drawing mode — floating instruction bar (interactive)
      if isMovingDrawing {
        VStack {
          Spacer()
          MoveDrawingBottomBar(onCancel: {
            exitMoveDrawingMode()
          })
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .padding(.horizontal, 20)
        .padding(.bottom, layoutSpec.moveBarBottomInset)
        .zIndex(51)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .coordinateSpace(name: LayoutSceneSpace.name)
    .blackSensorBar()
    // A fresh reference photo returns the auto-trace button to the handedness
    // side — a prior across-the-screen relocation lasts only that session.
    .onChange(of: cameraContext.backdropImage) { _, _ in
      autoTraceCornerOverride = nil
    }
    .onPreferenceChange(DIContainerFramePreferenceKey.self) { frame in
      canvasContainerFrame = frame
    }
    .onPreferenceChange(SplitEntryPanelFramePreferenceKey.self) { frame in
      entryPanelFrame = frame
    }
    .hidesFeatureTips(while: afterDoodlePromptDue || afterDoodlePrompt != nil)
    .background(CalendarReview.Observer(review: review))
    .onReceive(NotificationCenter.default.publisher(for: UIWindow.didResignKeyNotification)) {
      review.lostFocus($0)
    }
    .onDisappear { review.cancel() }
    .onChange(of: dataProvider.selectedDateItem) { review.cancel() }
    .onChange(of: dataProvider.selectedYear) { review.cancel() }
    .onChange(of: reviewBlocked) { if reviewBlocked { review.cancel() } }
    .onChange(of: afterDoodlePrompt) {
      review.noteChanged(presented: afterDoodlePrompt != nil, request: requestReview)
    }
    .postHogScreenView("Home")
    .alert("Subscription Ended", isPresented: $subscriptionManager.subscriptionJustExpired) {
      Button("OK") {
        subscriptionManager.acknowledgeExpiry()
      }
    } message: {
      Text("Your Joodle Pro subscription has ended. Some features are now limited.")
    }
  }

  private var calendarWithOffers: some View {
    calendarContent
    .moodSheet(
      day: $moodSheetDay, doodle: displayedDoodle,
      // Beside the calendar, so that the tapped day stays visible.
      over: layoutSpec.splitAxis == .horizontal ? entryPanelFrame : nil)
    .sheet(isPresented: $showPostTrialSheet, onDismiss: {
      launchModals.release(.postTrial(presenter))
      displayedPostTrial = false
    }) {
      StandalonePaywallView(
        source: postTrialOfferExpired ? "trial_offer_expired" : "trial_ended",
        context: .trialEnded(offerExpired: postTrialOfferExpired),
        onDisplay: recordPostTrialPresentation
      )
      .onChange(of: launchModals.owner) { _, owner in
        if owner != .postTrial(presenter) { showPostTrialSheet = false }
      }
    }
    .onChange(of: trialOfferManager.postTrialReason) { _, reason in
      let expected: TrialFunnelPhase.PostTrialReason = postTrialOfferExpired ? .offerExpired : .trialEnded
      if showPostTrialSheet, !subscriptionManager.isSubscribed, reason != expected {
        showPostTrialSheet = false
      }
    }
    .sheet(item: Binding<TrialInvitation?>(get: { trialInvitation }, set: { invitation in
      if invitation == nil, scenePhase == .active { LaunchModalCoordinator.shared.userDeclinedClaim(presenter: presenter) }
      trialInvitation = invitation
    }), onDismiss: {
      trialOfferManager.handleClaimSheetDismissed(presenter: presenter)
    }) { invitation in
      TrialClaimPaywallView(invitation: invitation, presenter: presenter) {
        quietCalendar && trialOfferManager.automaticInvitation == invitation
          && (invitation != .calendar || showsSavedDrawing())
      }
    }
    .environment(\.trialTraceTarget, traceTarget)
    .environment(\.trialTraceRequest, $pendingTrace)
    .onChange(of: traceTarget) { _, _ in
      pendingTrace = nil
      openingTrace = nil
    }
    .onChange(of: showDrawingCanvas) { _, showing in
      if showing {
        review.cancel()
        pendingTrace = nil
      } else {
        openingTrace = nil
      }
    }
    .task(id: showDrawingCanvas) {
      guard !showDrawingCanvas else { return }
      try? await Task.sleep(for: .milliseconds(800))
      guard !Task.isCancelled, quietCalendar, !reviewBlocked else { return }
      review.calendarReady(request: requestReview)
    }
    .onChange(of: launchModals.owner) { _, owner in
      guard pendingTrace != nil else { return }
      guard owner == nil else { pendingTrace = nil; return }
      navigateToSettings = false
    }
  }

  var body: some View {
    calendarWithOffers
    .alert(String(localized: "Move Doodle"), isPresented: $showMoveConfirmation) {
      Button(String(localized: "Move"), role: .none) {
        executeMoveDrawing()
      }
      Button(String(localized: "Cancel"), role: .cancel) {
        // Stay in move mode — user can pick another date
        moveTargetDate = nil
      }
    } message: {
      if let targetDate = moveTargetDate {
        Text(String(localized: "Move your doodle to \(CalendarDate.from(targetDate).displayString)?"))
      }
    }
    .onAppear {
      // Sync widget data when app launches — batch subscription + entries into one reload pass
      WidgetHelper.shared.updateSubscriptionStatus(reload: false)
      WidgetHelper.shared.updateWidgetData(in: modelContext)
    }
    .onMoodsChange { WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext) }
    .task {
      await subscriptionManager.updateSubscriptionStatus()
      await launchModals.awaitChangelogDecision()
      guard !Task.isCancelled else { return }
      subscriptionChecked = true
    }
    .onChange(of: drawnDays.count, initial: true) { _, count in
      trialOfferManager.updateDoodleCount(count)
    }
    .task(id: readyTrace?.id) { await openPendingTrace() }
    .task(id: calendarAction) { await scheduleCalendarAction() }
    .task(id: readyMoodDay) { await openRequestedMoodPicker() }
    .onChange(of: selectedCalendarDate) { _, day in
      if requestedMoodDay != day { requestedMoodDay = nil }
    }
    .onChange(of: moodSheetDay) { requestedMoodDay = nil }
    .onChange(of: scenePhase) { _, newPhase in
      switch newPhase {
      case .background:
        requestedMoodDay = nil
        // Avoid extra fetch/write contention if CloudKit is actively syncing while backgrounding.
        if cloudSyncManager.isSyncing {
          print("ContentView: Skipping background widget sync during active iCloud sync")
          WidgetHelper.shared.markWidgetDataOutdated()
        } else {
          // App went to background - sync data one final time
          WidgetHelper.shared.updateWidgetData(in: modelContext)
        }
      case .active:
        WidgetHelper.shared.updateOutdatedWidgetData(in: modelContext.container)
        // iOS may never wake the BGProcessingTask if the user rarely opens the
        // app. Catch up on foreground if the last auto-backup is overdue.
        BackupScheduler.shared.runBackupIfOverdue()
      default:
        break
      }
    }
    .task(id: pendingNavigation) {
      await navigateToRequestedDate()
    }
#if DEBUG
    .onReceive(NotificationCenter.default.publisher(for: .loadReferencePhotoFromDebug)) { _ in
      cameraContext.installDebugReferencePhoto()
    }
    .onReceive(NotificationCenter.default.publisher(for: .openSettingsFromDebug)) { _ in
      navigateToSettings = true
    }
    .onReceive(NotificationCenter.default.publisher(for: .openNotePromptFromDebug)) { _ in
      afterDoodlePrompt = AfterDoodlePrompt(
        day: .from(dataProvider.selectedDateItem?.date ?? Date()), isFirstDoodle: true,
        settings: afterDoodleSettings, hasMood: false, hasNote: false)
    }
#endif
    .onReceive(NotificationCenter.default.publisher(for: .openShareSheetFromDebug)) { _ in
      openShareSheet()
    }
  }

  private var pendingNavigation: CalendarNavigation? {
    guard scenePhase == .active, scrollProxy != nil, moveSource == nil, !isMovingDrawing else { return nil }
    return calendarNavigation?.destination(canvasOpen: showDrawingCanvas, noteOpen: isNoteEditing)
  }

  private func navigateToRequestedDate() async {
    guard let request = pendingNavigation, let scrollProxy else { return }
    let date = request.date
    let calendar = Calendar.current
    let year = calendar.component(.year, from: date)
    let yearChanged = year != dataProvider.selectedYear
    if yearChanged { dataProvider.selectedYear = year }
    let start = calendar.startOfDay(for: date)
    let item = DateItem(id: "\(Int(start.timeIntervalSince1970))", date: start)

    try? await Task.sleep(for: .milliseconds(yearChanged ? 300 : 100))
    guard !Task.isCancelled, pendingNavigation == request else { return }
    calendarNavigation = nil
    moodSheetDay = nil
    dataProvider.selectDateItem(item)
    scrollToRelevantDate(itemId: item.id, scrollProxy: scrollProxy, anchor: .center)

    requestedMoodDay = request.opensMoodPicker ? .from(date) : nil
    if request.opensMoodPicker { userPreferences.showsMoodView = true }

    if request.opensCanvas {
      editingDoodleIndex = 0
      entryHadDoodleOnCanvasOpen = selectedEntry?.drawingData != nil
      showDrawingCanvas = true
    }
  }

  private var readyMoodDay: CalendarDate? {
    guard quietCalendar, launchModals.owner == nil, requestedMoodDay == selectedCalendarDate else { return nil }
    return requestedMoodDay
  }

  private func openRequestedMoodPicker() async {
    guard let day = readyMoodDay else { return }
    // Gives the after-doodle popup its turn first, like the trial's sheets.
    try? await Task.sleep(for: .milliseconds(850))
    guard !Task.isCancelled, day == readyMoodDay else { return }
    requestedMoodDay = nil
    moodSheetDay = day
  }

  // MARK: - Conversion Funnel

  private func openPendingTrace() async {
    guard let request = readyTrace else { return }
    try? await Task.sleep(for: .milliseconds(850))
    guard !Task.isCancelled, request.id == readyTrace?.id else { return }
    guard let validated = TrialTraceRequest.consume(&pendingTrace, active: scenePhase == .active,
                                                   target: traceTarget, in: modelContext),
          subscriptionManager.hasPremiumAccess else { return }
    openingTrace = validated
    editingDoodleIndex = request.target.index
    entryHadDoodleOnCanvasOpen = selectedEntry?.drawingData != nil
    showDrawingCanvas = true
  }

  private func scheduleCalendarAction() async {
    guard let action = calendarAction else { return }
    try? await Task.sleep(for: .milliseconds(850))
    guard !Task.isCancelled, calendarAction == action else { return }
    await performCalendarAction(action)
  }

  private enum CalendarAction: Equatable {
    case activate
    case invite(TrialInvitation)
    case postTrial
  }

  private var selectedCalendarDate: CalendarDate? {
    guard let date = dataProvider.selectedDateItem?.date else { return nil }
    let selected = CalendarDate.from(date)
    return dataProvider.selectedYear == selected.year ? selected : nil
  }

  private var traceTarget: TrialTraceTarget? {
    TrialTraceTarget(scene: presenter, date: selectedCalendarDate, year: dataProvider.selectedYear, entry: selectedEntry)
  }

  private var readyTrace: TrialTraceRequest? {
    guard quietCalendar, launchModals.owner == nil else { return nil }
    return pendingTrace
  }

  private var quietCalendar: Bool {
    calendarAvailable && !showDrawingCanvas && afterDoodlePrompt == nil
  }

  private var reviewBlocked: Bool {
    !calendarAvailable || launchModals.owner != nil || showPostTrialSheet || trialInvitation != nil
      || pendingTrace != nil || calendarAction != nil
  }

  private var calendarAvailable: Bool {
    scenePhase == .active && subscriptionChecked && !setupPresented && !entryModalPresented
      && !navigateToSettings && !hideDynamicIslandView && !showingShareSheet
      && !isNoteEditing && moodSheetDay == nil && !isMovingDrawing && !isScrubbing && !subscriptionManager.subscriptionJustExpired
      && calendarNavigation == nil && scrollProxy != nil
  }

  private var firstDrawingSelected: Bool {
    guard let selectedCalendarDate, let selectedEntry else { return false }
    return selectedCalendarDate.dateString == trialOfferManager.firstDrawingDate
      && selectedEntry.dateString == selectedCalendarDate.dateString
      && selectedEntry.drawingData?.isEmpty == false && displayedDoodleIndex == 0
  }

  private func showsSavedDrawing() -> Bool {
    guard firstDrawingSelected, let selectedCalendarDate, let selectedEntry,
          let saved = try? DayEntry.records(on: selectedCalendarDate, in: ModelContext(modelContext.container)) else {
      return false
    }
    return saved.contains { $0.persistentModelID == selectedEntry.persistentModelID && $0.drawingData == selectedEntry.drawingData }
  }

  private var calendarAction: CalendarAction? {
    guard quietCalendar, launchModals.owner == nil, pendingTrace == nil,
          !showPostTrialSheet, trialInvitation == nil,
          !subscriptionManager.isSubscribed, !grace.isInGracePeriod else { return nil }

    if trialOfferManager.shouldPresentPostTrialSheet {
      return .postTrial
    }
    if let invitation = trialOfferManager.automaticInvitation {
      return invitation == .calendar && !firstDrawingSelected ? nil : .invite(invitation)
    }
    if trialOfferManager.needsActivation && firstDrawingSelected { return .activate }
    return nil
  }

  private func performCalendarAction(_ action: CalendarAction) async {
    switch action {
    case .activate:
      guard showsSavedDrawing() else { return }
      trialOfferManager.calendarDidShowDoodle()
    case .invite(let invitation):
      guard invitation != .calendar || showsSavedDrawing(), launchModals.take(.trialClaim(presenter)) else { return }
      trialInvitation = invitation
    case .postTrial:
      await LimitedTimeOfferManager.shared.refresh()
      guard !Task.isCancelled, calendarAction == .postTrial, launchModals.take(.postTrial(presenter)) else { return }
      postTrialOfferExpired = trialOfferManager.postTrialReason == .offerExpired
      showPostTrialSheet = true
    }
  }

  private func recordPostTrialPresentation() {
    guard !displayedPostTrial else { return }
    guard launchModals.owner == .postTrial(presenter), quietCalendar,
          trialOfferManager.shouldPresentPostTrialSheet,
          postTrialOfferExpired == (trialOfferManager.postTrialReason == .offerExpired) else {
      showPostTrialSheet = false
      return
    }
    displayedPostTrial = true
    trialOfferManager.markPostTrialSheetShown()
    AnalyticsManager.shared.track(
      .trialEndedSheetShown,
      properties: [.source: postTrialOfferExpired ? "offer_expired" : "trial_ended"]
    )
  }

  // MARK: - Grid Interaction Callbacks

  /// Create callbacks for JoodleGridInteractionView
  private func createGridCallbacks(geometry: GeometryProxy, scrollProxy: ScrollViewProxy) -> GridInteractionCallbacks {
    GridInteractionCallbacks(
      onScrubbingBegan: { location in
        if isMovingDrawing { return }
        highlightedId = nil
        isScrubbing = true
        dataProvider.clearSelection()

        let newId = getItemId(at: location, for: geometry)
        if highlightedId == nil { Haptic.play(with: .medium) }
        highlightedId = newId
      },
      onScrubbingChanged: { location in
        if isMovingDrawing { return }
        let newId = getItemId(at: location, for: geometry)
        if newId != highlightedId { Haptic.play() }
        highlightedId = newId
      },
      onScrubbingEnded: { _ in
        if isMovingDrawing { return }
        if let highlightedId, let item = dataProvider.getItem(from: highlightedId) {
          selectDateItem(item: item, scrollProxy: scrollProxy)
        }
        highlightedId = nil
        isScrubbing = false
      },
      onTap: { location in
        if isScrubbing { return }

        // Move mode: tap selects a target date
        if isMovingDrawing {
          guard let itemId = getItemId(at: location, for: geometry),
                let item = dataProvider.getItem(from: itemId)
          else { return }
          handleMoveModeTap(item: item)
          return
        }

        guard let itemId = getItemId(at: location, for: geometry),
              let item = dataProvider.getItem(from: itemId)
        else { return }
        selectDateItem(item: item, scrollProxy: scrollProxy)
        Haptic.play()
        let day = CalendarDate.from(item.date)
        if userPreferences.showsMoodView && MoodSheetDay.opensOnTap(day, in: modelContext) { moodSheetDay = day }
      }
    )
  }

  private func getItemId(at location: CGPoint, for geometry: GeometryProxy) -> String? {
    CalendarGridHelper.itemId(
      at: location,
      containerWidth: geometry.size.width,
      horizontalPadding: layoutSpec.gridHorizontalPadding(forContainerWidth: geometry.size.width),
      columns: CalendarGridHelper.columns,
      year: dataProvider.selectedYear,
      items: dataProvider.itemsInYear
    )
  }

  private func selectDateItem(item: DateItem, scrollProxy: ScrollViewProxy) {
    // Don't create entry here - only create when user actually saves content
    // This prevents empty entries from being created just by selecting a date
    dataProvider.selectDateItem(item)
    // A fixed split never resizes the grid, so the re-center that follows a
    // resize never comes; center here instead.
    scrollToRelevantDate(
      itemId: item.id, scrollProxy: scrollProxy,
      anchor: layoutSpec.splitIsResizable ? nil : .center)

  }

  /// `navigateToSettings` for the presentation this device uses: a split
  /// view on iPad, a push everywhere else; a constant `false` for the other.
  private func settingsPresentation(split: Bool) -> Binding<Bool> {
    split == (layoutContext.idiom == .pad) ? $navigateToSettings : .constant(false)
  }

  /// The selected day's entry when it has something to share, else `nil`.
  private var shareableSelectedEntry: DayEntry? {
    guard let selectedEntry, !selectedEntry.body.isEmpty || selectedEntry.drawingData != nil else { return nil }
    return selectedEntry
  }

  private func openShareSheet() {
    if let entry = shareableSelectedEntry {
      let hasDrawing = entry.drawingData.map { !$0.isEmpty } ?? false
      AnalyticsManager.shared.trackShareCardOpened(hasDrawing: hasDrawing, hasText: !entry.body.isEmpty)
    }
    showingShareSheet = true
  }

  @ToolbarContentBuilder
  private var sensorBarToolbarItems: some ToolbarContent {
    if showsSensorBarControls {
      ToolbarItem(placement: .topBarTrailing) {
        MoodViewButton(inSensorBar: true)
          .tint(.primary)
      }
      if #available(iOS 26.0, *) {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          UIApplication.shared.hideKeyboard()
          navigateToSettings = true
        } label: {
          Label("Settings", systemImage: "gearshape")
        }
        .tint(.primary)
      }
      if #available(iOS 26.0, *) {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button(action: openShareSheet) {
          Label("Share", systemImage: "square.and.arrow.up")
        }
        .tint(.primary)
      }
    }
  }

  // MARK: - Move Drawing Mode

  /// Enter move drawing mode — store source entry and collapse bottom panel
  private func enterMoveDrawingMode(doodleIndex: Int) {
    guard let entry = selectedEntry,
          entry.doodles.indices.contains(doodleIndex),
          let date = dataProvider.selectedDateItem?.date
    else { return }

    moveSource = DayEntry.DrawingSlot(date: .from(date), entry: entry, index: doodleIndex)

    // Collapse bottom panel by clearing selection
    dataProvider.clearSelection()

    // Activate move mode after a brief delay so the panel collapse animation plays
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      withAnimation(.springFkingSatifying) {
        isMovingDrawing = true
      }
      rippleOrigin = CGPoint(x: layoutContext.size.width / 2, y: layoutContext.size.height / 2)
      rippleTrigger += 1
    }

    Haptic.play(with: .medium)
  }

  private func exitMoveDrawingMode(movedTo target: Date? = nil) {
    let date = target ?? moveSourceDate
    withAnimation(.springFkingSatifying) {
      isMovingDrawing = false
    }
    moveSource = nil
    moveTargetDate = nil

    guard let date, calendarNavigation == nil else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      guard moveSource == nil, let scrollProxy,
            let item = dataProvider.selectAfterMove(date, navigation: calendarNavigation, canvasOpen: showDrawingCanvas) else { return }
      scrollToRelevantDate(itemId: item.id, scrollProxy: scrollProxy, anchor: layoutSpec.splitIsResizable ? nil : .center)
    }
  }

  /// Handle a tap in move drawing mode — check if target is valid and show confirmation
  private func handleMoveModeTap(item: DateItem) {
    // A day can receive the moved doodle as long as it isn't already at the
    // per-day doodle cap.
    let targetEntry = DayEntry.preferredEntry(for: item.date, in: entries)
    if let targetEntry, !targetEntry.canAddDoodle { return }

    // Ignore taps on the source date itself
    if let sourceDate = moveSourceDate,
       Calendar.current.isDate(item.date, inSameDayAs: sourceDate) {
      return
    }

    // Valid target — show confirmation
    moveTargetDate = item.date
    showMoveConfirmation = true
    Haptic.play()
  }

  /// Execute the drawing move from source to target date
  private func executeMoveDrawing() {
    guard let targetDate = moveTargetDate,
          let sourceDate = moveSourceDate
    else { return }

    guard let moveSource, let freshSourceEntry = try? moveSource.moveSource(in: modelContext) else {
      exitMoveDrawingMode()
      return
    }
    let sourceIndex = moveSource.index
    let sourceDoodle = freshSourceEntry.doodles[sourceIndex]

    // 1. Get or create the target entry
    let targetEntry = DayEntry.findOrCreate(for: targetDate, in: modelContext)
    guard targetEntry.appendDoodle(
      drawingData: sourceDoodle.drawingData,
      thumbnail20: sourceDoodle.thumbnail20,
      thumbnail200: sourceDoodle.thumbnail200
    ) else {
      exitMoveDrawingMode()
      return
    }

    // 3. Remove the doodle from the source
    freshSourceEntry.removeDoodle(at: sourceIndex)

    // 4. If source entry is now empty (no doodles, no text), delete it
    if freshSourceEntry.isEmpty {
      modelContext.delete(freshSourceEntry)
    }

    // 5. Save
    try? modelContext.save()

    // 6. Sync widgets
    WidgetHelper.shared.scheduleWidgetDataUpdate(in: modelContext)

    // 7. Track analytics
    AnalyticsManager.shared.trackDrawingMoved(
      fromDate: CalendarDate.from(sourceDate).dateString,
      toDate: CalendarDate.from(targetDate).dateString
    )

    // 8. Haptic feedback
    Haptic.play(with: .medium)

    exitMoveDrawingMode(movedTo: targetDate)
  }

  /// Set of dateStrings that have drawings (for move mode target filtering)
  private var datesWithDrawings: Set<String> {
    Set(entries.compactMap { entry in
      guard let data = entry.drawingData, !data.isEmpty else { return nil }
      return entry.dateString
    })
  }

  /// Source date string for the drawing being moved
  private var moveSourceDateString: String? {
    guard let date = moveSourceDate else { return nil }
    return CalendarDate.from(date).dateString
  }

  // MARK: Layout Calculations
  /// Scrolls to center the selected item by its ID
  private func scrollToRelevantDate(
    itemId: String, scrollProxy: ScrollViewProxy, anchor: UnitPoint? = nil
  ) {
    // When centering with bottom view visible, offset downward to account for the header overlay
    // so the item lands at the true visual center of the unobscured area.
    // Only apply when the top view is compressed (bottom view shown), not at fullscreen.
    guard let row = dataProvider.gridRow(for: itemId) else { return }
    let effectiveAnchor = anchor == .center && isBottomViewVisible ? selectedRowAnchor : anchor
    withAnimation(.springFkingSatifying) {
      scrollProxy.scrollTo(row, anchor: effectiveAnchor)
    }
  }

  private var selectedRowAnchor: UnitPoint {
    guard yearGridViewSize.height > 0 else { return .center }
    return UnitPoint(x: 0.5, y: 0.5 + (headerHeight - 40) / (2 * yearGridViewSize.height))
  }

  /// Scrolls to today's date or first day of year
  private func scrollToTodayOrTop(scrollProxy: ScrollViewProxy) {
    let currentYear = Calendar.current.component(.year, from: Date())

    withAnimation(.springFkingSatifying) {
      if dataProvider.selectedYear != currentYear {
        // For non-current years, scroll to the top spacer to show first row properly
        scrollProxy.scrollTo("topSpacer", anchor: .top)
      } else {
        let targetId = dataProvider.getRelevantDateId(for: Date())
        if let row = dataProvider.gridRow(for: targetId) {
          scrollProxy.scrollTo(row, anchor: .center)
        }
      }
    }
  }

  private func getFormattedDate(_ date: Date) -> String {
    return date.formatted(date: .abbreviated, time: .omitted)
  }

  /// Ask the drawing canvas to run its save flow (saving state UI → persist),
  /// after which it drives the actual collapse via its `onDismiss`. This keeps
  /// the synchronous CloudKit save from freezing the collapse animation — the
  /// canvas shows an explicit saving state instead, then dismisses smoothly.
  private func requestCanvasSaveAndDismiss() {
    // Disallow dismissing the canvas while the camera reference is live. The
    // user returns to drawing mode via the in-canvas exit-camera button
    // (`cancelLive`) and dismisses from there. Dismissing straight from live
    // mode raced the camera-session teardown against the container collapse —
    // leaving the canvas stuck black — and there's already a clear way back.
    if cameraContext.mode == .live {
      return
    }
    // Also block while the shutter is mid-cycle (close → camera swap → open):
    // dismissing mid-cycle races the camera session lifecycle (we've seen it
    // crash on `stopRunning` during the prep config lock). Once the cycle
    // settles the user can dismiss normally.
    if cameraContext.isShutterCycling {
      return
    }
    canvasSaveDismissTrigger = true
  }

  private func performDrawingCanvasDismiss() {
    let selectedDate = dataProvider.selectedDateItem?.date

    // Close the drawing canvas first
    showDrawingCanvas = false
    guard calendarNavigation == nil, let date = selectedDate else { return }

    let day = CalendarDate.from(date)
    let entry = DayEntry.preferredEntry(for: date, in: entries)
    guard let prompt = AfterDoodlePrompt(
      day: day,
      isFirstDoodle: !entryHadDoodleOnCanvasOpen && entry?.drawingData != nil,
      settings: afterDoodleSettings,
      // A day whose mood cannot be read is not asked for one.
      hasMood: (try? DayMood.hasMood(on: day, in: modelContext)) ?? true,
      hasNote: !(entry?.body.isEmpty ?? true)
    ) else { return }

    afterDoodlePromptDue = true
    // Show the popup after a short delay for smooth transition
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      withAnimation {
        afterDoodlePrompt = prompt
      }
      afterDoodlePromptDue = false
    }
  }

  private var afterDoodleSettings: AfterDoodlePrompt.Settings {
    AfterDoodlePrompt.Settings(
      asksMood: userPreferences.promptForMoodAfterDoodling, asksNote: userPreferences.promptForNotesAfterDoodling)
  }
}

extension AppDataProvider {
  func gridItemOnAppear(today: Date = Date(), preparedTrace: TrialTraceRequest?) -> DateItem? {
    if preparedTrace != nil { return selectedDateItem }
    guard selectedYear == Calendar.current.component(.year, from: today),
          let item = getItem(from: getRelevantDateId(for: today)) else { return nil }
    selectDateItem(item)
    return item
  }

  func selectAfterMove(_ date: Date, navigation: CalendarNavigation?, canvasOpen: Bool) -> DateItem? {
    guard navigation == nil, !canvasOpen, selectedDateItem == nil else { return nil }
    selectDate(date)
    return selectedDateItem
  }
}

#Preview {
  ContentView(calendarNavigation: .constant(nil))
    .modelContainer(for: [DayEntry.self, DayMood.self], inMemory: true)
    .environment(\.userPreferences, UserPreferences.shared)
    .preferredColorScheme(.light)
}

private extension View {
  @ViewBuilder func initialGridPosition(for year: Int, review: CalendarReview) -> some View {
    if #available(iOS 18, *) {
      defaultScrollAnchor(CalendarGridHelper.initialScrollAnchor(for: year), for: .initialOffset)
        .onScrollPhaseChange(review.gridPhaseChanged)
    } else {
      self
    }
  }

  /// Remove the title from the navigation bar, keeping it as the back button's
  /// label on pushed screens. Before iOS 18 the bar is never shown, so this
  /// returns the view unchanged.
  @ViewBuilder func removingNavigationBarTitle() -> some View {
    if #available(iOS 18, *) {
      toolbar(removing: .title)
    } else {
      self
    }
  }
}
