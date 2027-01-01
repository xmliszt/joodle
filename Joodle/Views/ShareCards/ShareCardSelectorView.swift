//
//  ShareCardSelectorView.swift
//  Joodle
//
//  Created by Li Yuxuan on 10/8/25.
//

import SwiftUI
import SwiftData
import Photos


/// Mode for the share card selector
enum ShareCardMode {
  case entry(entry: DayEntry?, date: Date)
  case yearGrid(year: Int)

  @MainActor fileprivate var shareCopy: ShareCardMode {
    switch self {
    case .entry(let entry, let date): .entry(entry: entry?.shareCopy, date: date)
    case .yearGrid: self
    }
  }
}

private extension DayEntry {
  /// Freeze the drawing and note before an import can edit the day during export.
  @MainActor var shareCopy: DayEntry {
    DayEntry(body: body, calendarDate: calendarDate ?? CalendarDate.from(createdAt), drawingData: drawingData)
  }
}

/// What a share card covers: one day, or a week, month or year of the grid.
enum ShareCardScope: CaseIterable {
  case day, week, month, year
}

/// Sizes of the share sheet's preview and controls for the space it is given.
struct ShareSheetMetrics: Equatable {
  static let margin: CGFloat = 24
  static let bottomInset: CGFloat = 16
  /// Largest side a preview is drawn at, so a tall iPad sheet doesn't blow it up.
  static let maxPreviewWidth: CGFloat = 520
  /// Height kept for the details and the action bar under a stacked preview.
  static let stackedControlsHeight: CGFloat = 290

  /// `true` if the controls sit in a column beside the preview; `false` when
  /// they stack under it.
  var isSideBySide: Bool
  var previewWidth: CGFloat
  var controlsWidth: CGFloat

  /// Lay the sheet out whichever way draws the larger preview in `size`.
  init(size: CGSize) {
    let columnWidth = min(max(size.width * 0.4, 260), 360)
    let besidePreview = min(size.height - Self.margin * 2, size.width - columnWidth - Self.margin * 3)
    let stackedPreview = min(size.width - Self.margin * 2, size.height - Self.stackedControlsHeight)
    isSideBySide = besidePreview > stackedPreview
    controlsWidth = isSideBySide ? columnWidth : size.width
    previewWidth = max(min(max(besidePreview, stackedPreview), Self.maxPreviewWidth), 160)
  }
}

struct ShareCardSelectorView: View {
  /// The entry and date to share as a card, or `nil` when there is no day to share.
  /// A day with only a mood has no entry.
  let day: (entry: DayEntry?, date: Date)?
  let initialYear: Int
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.modelContext) private var modelContext
  @Environment(\.cloudSyncManager) private var sync

  @StateObject private var subscriptionManager = SubscriptionManager.shared
  @State private var scope: ShareCardScope = .year
  @State private var selectedStyle: ShareCardStyle = .minimal
  @State private var isSharing = false
  @State private var shareItem: ShareItem?
  @State private var previewColorScheme: ColorScheme = (UserPreferences.shared.preferredColorScheme ?? .light)

  // Year grid data (loaded when in yearGrid mode)
  @State private var yearEntries: [ShareCardDayEntry] = []
  @State private var yearPercentage: Double = 0.0

  // Year grid data selection
  @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
  @State private var earliestYear: Int = Calendar.current.component(.year, from: Date())
  @State private var showYearPicker: Bool = false

  // Week grid data
  @State private var selectedWeekStart: Date = Date()
  @State private var weekEntries: [DayEntry] = []

  // Month grid data
  @State private var selectedMonth: Int = Calendar.current.component(.month, from: Date())
  @State private var monthEntries: [DayEntry] = []

  // Pictures for the previews of the selected scope, and the day's photo for its video previews
  @State private var previews = ShareCardPreviews()
  @State private var photoRoll: PhotoRollPage?
  @Environment(\.locale) private var locale
  @State private var choices = ShareDoodleChoices()

  // Every day's mood, for the mood cards
  @State private var moodsByDate: [String: Mood] = [:]

  // Quick-jump picker sheets
  @State private var showWeekPicker: Bool = false
  @State private var showMonthPicker: Bool = false

  // Animated export progress
  @State private var exportProgress: Double = 0.0
  @State private var isExportingAnimated: Bool = false
  @State private var exportFailed: Bool = false

  // Anchor for the page-indicator pill clock. Reset whenever the active style
  // changes so the pill restarts in step with the preview's looping playback.
  @State private var pageProgressEpoch: Date = Date()

  // Instagram share state
  @State private var isSharingToInstagram: Bool = false

  // Paywall shown when a free user tries to share a Joodle Pro–only card.
  @State private var showPaywall: Bool = false

  /// Instagram brand gradient (top-left yellow → orange → pink → purple bottom-right)
  private var instagramGradient: LinearGradient {
    LinearGradient(
      colors: [
        Color(red: 0.99, green: 0.85, blue: 0.47),
        Color(red: 0.96, green: 0.52, blue: 0.16),
        Color(red: 0.87, green: 0.16, blue: 0.48),
        Color(red: 0.51, green: 0.22, blue: 0.69),
        Color(red: 0.32, green: 0.36, blue: 0.83)
      ],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  /// Whether the Instagram quick-share button should be shown for the current style
  private var showsInstagramButton: Bool {
    InstagramShareHelper.isInstagramInstalled
  }

  /// Check if the selected year is the current year
  private var isCurrentYear: Bool {
    selectedYear == Calendar.current.component(.year, from: Date())
  }

  /// Returns the percentage only if it's the current year, otherwise nil
  private var displayPercentage: Double? {
    isCurrentYear ? yearPercentage : nil
  }

  /// Check if user is a Joodle Pro subscriber
  private var isJoodlePro: Bool {
    subscriptionManager.hasPremiumAccess
  }

  /// The dedicated wiggly cards are Joodle Pro–only. Free users can browse
  /// (and preview) them, but must subscribe before sharing.
  private var selectedStyleRequiresPro: Bool {
    selectedStyle.forcesWiggle && !isJoodlePro
  }

  private var mode: ShareCardMode {
    if scope == .day, let day {
      return .entry(entry: day.entry, date: day.date)
    }
    return .yearGrid(year: selectedYear)
  }

  private var availableScopes: [ShareCardScope] {
    ShareCardScope.available(hasDay: day != nil)
  }

  private var availableStyles: [ShareCardStyle] {
    guard scope == .day, let day else { return PhotoRollPage.styles(scope: scope, page: photoRoll) }
    let isFuture = Calendar.current.startOfDay(for: day.date) > Calendar.current.startOfDay(for: Date())
    return ShareCardStyle.dayStyles(for: day.entry, isFuture: isFuture)
  }

  private var navigationTitle: String {
    if selectedStyle.isWeekStyle {
      return String(localized: "Share Your Week")
    }
    if selectedStyle.isMonthStyle {
      return String(localized: "Share Your Month")
    }
    switch mode {
    case .entry:
      return String(localized: "Share Your Day")
    case .yearGrid:
      return String(localized: "Share Year \(selectedYear, format: .number.grouping(.never))")
    }
  }

  /// The currently selected year (can be navigated away from the initial mode year)
  private var currentModeYear: Int {
    selectedYear
  }

  /// Formatted week date range string for navigation display
  private var weekDateRangeString: String {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("MMMd")
    let endDate = Calendar.current.date(byAdding: .day, value: 6, to: selectedWeekStart) ?? selectedWeekStart
    return "\(formatter.string(from: selectedWeekStart)) - \(formatter.string(from: endDate))"
  }

  /// Formatted month string for navigation display
  private var monthDisplayString: String {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("yMMMM")
    let components = DateComponents(year: currentModeYear, month: selectedMonth, day: 1)
    guard let date = Calendar.current.date(from: components) else { return "" }
    return formatter.string(from: date)
  }

  var body: some View {
    NavigationView {
      GeometryReader { geometry in
        let metrics = ShareSheetMetrics(size: geometry.size)
        Group {
          if metrics.isSideBySide {
            HStack(spacing: 0) {
              previewColumn(previewWidth: metrics.previewWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
              VStack(spacing: 0) {
                Spacer(minLength: 16)
                styleDetails
                Spacer(minLength: 24)
                actionBar
              }
              .frame(width: metrics.controlsWidth)
              .padding(.trailing, ShareSheetMetrics.margin)
              .padding(.bottom, ShareSheetMetrics.bottomInset)
            }
          } else {
            VStack(spacing: 0) {
              previewColumn(previewWidth: metrics.previewWidth)
                .frame(maxHeight: .infinity)
              styleDetails
                .padding(.top, 8)
              actionBar
                .padding(.top, 28)
                .padding(.horizontal, ShareSheetMetrics.margin)
                .padding(.bottom, ShareSheetMetrics.bottomInset)
            }
          }
        }
        .animation(.springFkingSatifying, value: metrics.isSideBySide)
      }
      .background(Color.backgroundColor)
      .blackSensorBar()
      .darkSheetSensorBarButtons()
      .navigationTitle(navigationTitle)
      .onChange(of: scope) { _, _ in
        if let first = availableStyles.first {
          selectedStyle = first
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          Picker(navigationTitle, selection: $scope) {
            ForEach(availableScopes, id: \.self) { scope in
              Text(scope.title).tag(scope)
            }
          }
          .pickerStyle(.segmented)
          .fixedSize()
          .disabled(isSharing || isExportingAnimated)
          .environment(\.colorScheme, colorScheme)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
              .foregroundColor(.primary)
          }
          .disabled(isSharing || isExportingAnimated)
        }
      }
      .sheet(item: $shareItem) { item in
        ShareSheet(items: item.items)
          .sheetKeepingContentColorScheme()
      }
      .sheet(isPresented: $showPaywall) {
        StandalonePaywallView(source: "wiggly_share_card")
      }
      .sheet(isPresented: $showYearPicker) {
        YearPickerSheet(earliestYear: earliestYear, selectedYear: $selectedYear) {
          loadYearData(for: selectedYear)
          selectedWeekStart = computeWeekStart(for: Calendar.current.date(from: DateComponents(year: selectedYear, month: 1, day: 1)) ?? Date())
          selectedMonth = 1
          loadWeekData(for: selectedWeekStart)
          loadMonthData(for: selectedYear, month: 1)
        }
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.visible)
        .sheetBesideSensorBar(colorScheme: colorScheme)
      }
      .sheet(isPresented: $showWeekPicker) {
        WeekPickerSheet(
          year: currentModeYear,
          startOfWeek: UserPreferences.shared.startOfWeek,
          selectedWeekStart: $selectedWeekStart
        ) {
          loadWeekData(for: selectedWeekStart)
        }
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.visible)
        .sheetBesideSensorBar(colorScheme: colorScheme)
      }
      .sheet(isPresented: $showMonthPicker) {
        MonthPickerSheet(
          year: currentModeYear,
          selectedMonth: $selectedMonth
        ) {
          loadMonthData(for: currentModeYear, month: selectedMonth)
        }
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.visible)
        .sheetBesideSensorBar(colorScheme: colorScheme)
      }
      .onAppear {
        setupInitialState()
      }
      .task(id: rollRequest) { [request = rollRequest] in
        await loadPhotoRoll(request)
      }
      .tracksEarliestYear($earliestYear)
      .onMoodsChange { loadMoods() }
      .modifier(ShareCardPictureLoader(
        request: pictureRequest(for: scope.pictureStyle), preview: $previews.finished,
        selection: { selectedDrawings(for: scope.pictureStyle) }))
      .modifier(ShareCardPictureLoader(request: pictureRequest(for: .animatedMinimalVideo), preview: $previews.replay))
      .onChange(of: colorScheme) { _, newScheme in
        // Only sync with system when user preference is set to follow system
        guard UserPreferences.shared.preferredColorScheme == nil else { return }
        previewColorScheme = newScheme
      }
      .task {
        // Verify subscription status when accessing share cards (premium feature)
        await subscriptionManager.verifySubscriptionForAccess()
      }
      .interactiveDismissDisabled(isSharing || isExportingAnimated)
      .alert("Error", isPresented: $exportFailed) {
        Button("OK", role: .cancel) {}
      } message: {
        Text("A system error occurred. Please try again later.")
      }
      .postHogScreenView("Share Card")
      // This screen is presented as a sheet, so the app-root feature-tip
      // overlay is occluded by it. Host a second overlay here (the manager is a
      // shared singleton) so the Instagram-share tip can surface over the sheet.
      .overlay {
        FeatureTipOverlayView()
      }
      .hidesFeatureTips(except: [FeatureTipDefinitions.AnchorID.instagramShare])
    }
    .pageSizedPresentation()
  }

  // MARK: - Layout

  /// Return the swipeable card previews, each drawn `previewWidth` wide.
  private func previewCarousel(previewWidth: CGFloat) -> some View {
    TabView(selection: $selectedStyle) {
      ForEach(availableStyles) { style in
        cardPreview(style: style, width: previewWidth)
          .tag(style)
      }
    }
    .tabViewStyle(.page(indexDisplayMode: .never))
    // A new pager per scope. A kept one stays on its old page number and selects that card in the new list.
    .id(scope)
    // Square, so the dots below sit against the card rather than the column's bottom.
    .frame(height: previewWidth)
    .disabled(isSharing || isExportingAnimated)
    .onChange(of: selectedStyle) { _, newStyle in
      AnalyticsManager.shared.trackShareCardStyleSelected(style: newStyle.rawValue)
      if newStyle.isWeekStyle && weekEntries.isEmpty {
        loadWeekData(for: selectedWeekStart)
      } else if newStyle.isMonthStyle && monthEntries.isEmpty {
        loadMonthData(for: currentModeYear, month: selectedMonth)
      }
      // Restart the indicator pill clock in step with the new preview.
      pageProgressEpoch = Date()
    }
    .onAppear { pageProgressEpoch = Date() }
  }

  /// Return the carousel with its page dots under it.
  private func previewColumn(previewWidth: CGFloat) -> some View {
    VStack(spacing: 16) {
      previewCarousel(previewWidth: previewWidth)
      // Video styles morph the active page into a progress pill whose fill
      // tracks the exported video's playback; driven off a TimelineView clock
      // so the fill matches playback time without drift.
      TimelineView(.animation) { timeline in
        PageIndicatorView(
          totalPages: availableStyles.count,
          currentPage: availableStyles.firstIndex(of: selectedStyle) ?? 0,
          progress: pageIndicatorProgress(at: timeline.date),
          activeShowsProgress: selectedStyle.isVideoStyle
        )
      }
    }
  }

  /// The style's name and description, and the period navigator.
  private var styleDetails: some View {
    VStack(spacing: 20) {
      VStack(spacing: 6) {
        Text(selectedStyle.displayName)
          .font(.appFont(size: 17, weight: .bold))
          .foregroundColor(.textColor)
        Text(selectedStyle.description)
          .font(.appFont(size: 15))
          .foregroundColor(.secondaryTextColor)
          .multilineTextAlignment(.center)
      }
      .padding(.horizontal, ShareSheetMetrics.margin)
      .animation(.springFkingSatifying, value: selectedStyle)

      Group {
        if selectedStyle.isWeekStyle {
          weekNavigationView
        } else if selectedStyle.isMonthStyle {
          monthNavigationView
        } else if selectedStyle.isYearGridStyle {
          yearNavigationView
        }
      }
      .padding(.horizontal, 4)
      .background(Color.secondaryTextColor.opacity(0.1), in: Capsule())
    }
  }

  /// Theme toggle, Share and, when Instagram is installed, Instagram.
  @ViewBuilder
  private var actionBar: some View {
    if #available(iOS 26.0, *) {
      GlassEffectContainer(spacing: 12) {
        HStack(spacing: 12) {
          themeToggleButton
            .glassEffect(.regular.interactive())
            .disabled(isSharing || isExportingAnimated)
          shareButton(waitingForRoll: waitingForRoll, action: shareAction(shareCard))
            .glassEffect(.regular.interactive())
            .disabled(isSharing || shareItem != nil || isExportingAnimated)
          if showsInstagramButton {
            instagramShareButton(waitingForRoll: waitingForRoll, action: shareAction(shareToInstagram))
              .glassEffect(.regular.interactive())
              .disabled(isSharing || isSharingToInstagram || isExportingAnimated)
          }
        }
      }
    } else {
      HStack(spacing: 12) {
        themeToggleButton
          .disabled(isSharing || isExportingAnimated)
        shareButton(waitingForRoll: waitingForRoll, action: shareAction(shareCard))
          .disabled(isSharing || shareItem != nil || isExportingAnimated)
        if showsInstagramButton {
          instagramShareButton(waitingForRoll: waitingForRoll, action: shareAction(shareToInstagram))
            .disabled(isSharing || isSharingToInstagram || isExportingAnimated)
        }
      }
    }
  }

  private var waitingForRoll: Bool {
    selectedStyle.isPhotoRoll && photoRoll?.displayedImage(for: rollRequest) == nil
  }

  func shareButton(waitingForRoll: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        if isSharing || isExportingAnimated {
          Text(exportProgress, format: .percent.precision(.fractionLength(0)))
            .font(.appFont(size: 18, weight: .semibold))
            .contentTransition(.numericText())
            .animation(.springFkingSatifying, value: exportProgress)
        } else {
          if selectedStyleRequiresPro {
            Image(systemName: "lock.fill")
              .font(.appFont(size: 16, weight: .semibold))
          }
          Text(shareButtonText)
            .font(.appFont(size: 18, weight: .semibold))
        }
      }
      .foregroundColor(.appAccentContrast)
      .frame(maxWidth: .infinity)
      .frame(height: 56)
      .background(.appAccent)
      .clipShape(Capsule())
    }
    .disabled(waitingForRoll)
  }

  // MARK: - Theme Toggle Button

  @ViewBuilder
  private var themeToggleButton: some View {
    Button {
      withAnimation(.springFkingSatifying) {
        previewColorScheme = previewColorScheme == .light ? .dark : .light
      }
    } label: {
      Image(systemName: previewColorScheme == .light ? "sun.max.fill" : "moon.stars.fill")
        .font(.appFont(size: 18, weight: .semibold))
        .foregroundColor(.textColor)
        .frame(width: 56, height: 56)
        .contentShape(Circle())
    }
  }

  // MARK: - Instagram Share Button

  @ViewBuilder
  func instagramShareButton(waitingForRoll: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      ZStack {
        if isSharingToInstagram {
          ProgressView()
            .tint(.white)
        } else {
          Image("Social/instagram")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: 26, height: 26)
            .foregroundColor(.white)
        }
      }
      .frame(width: 56, height: 56)
      .background(instagramGradient)
      .clipShape(Circle())
    }
    .disabled(waitingForRoll)
    .featureTip(FeatureTipDefinitions.AnchorID.instagramShare)
  }

  // MARK: - Share Button Customization

  private var shareButtonIcon: String {
    return selectedStyle.icon
  }

  private var shareButtonText: LocalizedStringResource {
    if selectedStyle.isAnimatedStyle {
      return "Share"
    }
    return "Share"
  }

  // MARK: - Format Badge

  @ViewBuilder
  private func formatBadge(text: String, color: Color) -> some View {
    Text(text)
      .font(.appFont(size: 10, weight: .bold))
      .foregroundColor(.white)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(color)
      .clipShape(Capsule())
  }

  private func setupInitialState() {
    // Respect user preference; default to current system theme when set to follow system
    previewColorScheme = UserPreferences.shared.preferredColorScheme ?? colorScheme

    let year = initialYear
    selectedYear = year
    earliestYear = min(earliestYear, year)
    loadYearData(for: year)
    loadMoods()
    let currentYear = Calendar.current.component(.year, from: Date())
    if let day {
      selectedWeekStart = computeWeekStart(for: day.date)
      selectedMonth = Calendar.current.component(.month, from: day.date)
    } else if year == currentYear {
      selectedWeekStart = computeWeekStart(for: Date())
      selectedMonth = Calendar.current.component(.month, from: Date())
    } else {
      let firstOfYear = Calendar.current.date(from: DateComponents(year: year, month: 1, day: 1)) ?? Date()
      selectedWeekStart = computeWeekStart(for: firstOfYear)
      selectedMonth = 1
    }
    // Pre-load week and month data
    loadWeekData(for: selectedWeekStart)
    loadMonthData(for: year, month: selectedMonth)
  }

  private func loadMoods() {
    moodsByDate = ShareCardRenderer.shared.loadMoods(from: modelContext)
  }

  private var rollRequest: PhotoRollPage.Request? {
    PhotoRollPage.period(scope: scope, year: selectedYear, month: selectedMonth, weekStart: selectedWeekStart).map {
      .init(period: $0, importedAt: sync.lastObservedImport, prepare: PhotoRollPage.prepare(for: selectedStyle),
            locale: locale, theme: UserPreferences.shared.accentColor, scheme: previewColorScheme, watermark: exportWatermark)
    }
  }

  private func loadPhotoRoll(_ request: PhotoRollPage.Request?) async {
    guard let request else { photoRoll = nil; return }
    await PhotoRollPage.update(request, after: photoRoll, in: modelContext.container) { page in
      selectedStyle = PhotoRollPage.selection(selectedStyle, scope: scope, page: page)
      photoRoll = page
    }
  }

  private func pictureRequest(for style: ShareCardStyle) -> ShareCardPreview.Request {
    let entries = style.photoEntries(day: day?.entry, week: weekEntries, month: monthEntries)
    let pictureStyle = previews.selection(for: style, scope: scope).style
    return .init(
      drawings: entries.compactMap(\.drawingData), style: pictureStyle, importedAt: sync.lastObservedImport,
      grid: style.hasDoodleChoices ? entries.map(\.doodles) : [])
  }

  private func selectedDrawings(for style: ShareCardStyle) -> [Data] {
    choices.entries(for: style, week: weekEntries, month: monthEntries, day: day?.entry).compactMap(\.drawingData)
  }

  /// Capture the pictures displayed with this button, even if a load finishes before the next redraw.
  private func shareAction(_ export: @escaping (ShareCardPictures, UIImage?) -> Void) -> () -> Void {
    if selectedStyle.isPhotoRoll {
      return { [photoRoll] in
        photoRoll?.share(selected: selectedStyle, current: rollRequest) { export([:], $0) }
      }
    }
    let preview = previews.selection(for: selectedStyle, scope: scope).preview
    let displayed = pictureRequest(for: selectedStyle)
    return {
      guard choices.moving.isEmpty else { return }
      preview.share(
        displayed: displayed, current: pictureRequest(for: selectedStyle),
        selected: selectedDrawings(for: selectedStyle)) { export($0, nil) }
    }
  }

  private func loadYearData(for year: Int) {
    yearPercentage = ShareCardRenderer.shared.calculateYearProgress(for: year)
    yearEntries = ShareCardRenderer.shared.loadEntriesForYear(year, from: modelContext)
  }

  private func loadWeekData(for weekStart: Date) {
    weekEntries = ShareCardRenderer.shared.loadEntriesForWeek(weekStart, from: modelContext)
  }

  private func loadMonthData(for year: Int, month: Int) {
    monthEntries = ShareCardRenderer.shared.loadEntriesForMonth(year, month: month, from: modelContext)
  }

  /// Compute the start of the week containing the given date, respecting user preference
  private func computeWeekStart(for date: Date) -> Date {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: date)
    let weekday = calendar.component(.weekday, from: today)
    let offset: Int
    if UserPreferences.shared.startOfWeek.lowercased() == "monday" {
      offset = (weekday - 2 + 7) % 7
    } else {
      offset = weekday - 1
    }
    return calendar.date(byAdding: .day, value: -offset, to: today)!
  }

  // MARK: - Week/Month Navigation

  private var weekNavigationView: some View {
    HStack(spacing: 4) {
      Button {
        navigateWeek(by: -1)
      } label: {
        Image(systemName: "chevron.left")
          .font(.appFont(size: 16, weight: .semibold))
          .foregroundColor(canNavigateWeekBackward ? .textColor : .secondaryTextColor.opacity(0.3))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .disabled(!canNavigateWeekBackward)

      Button {
        showWeekPicker = true
      } label: {
        HStack(spacing: 4) {
          Text(weekDateRangeString)
            .font(.appFont(size: 14, weight: .medium))
            .foregroundColor(.textColor)
          Image(systemName: "chevron.up.chevron.down")
            .font(.appFont(size: 10, weight: .medium))
            .foregroundColor(.secondaryTextColor)
        }
        .frame(minWidth: 140)
      }

      Button {
        navigateWeek(by: 1)
      } label: {
        Image(systemName: "chevron.right")
          .font(.appFont(size: 16, weight: .semibold))
          .foregroundColor(canNavigateWeekForward ? .textColor : .secondaryTextColor.opacity(0.3))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .disabled(!canNavigateWeekForward)
    }
    .animation(.springFkingSatifying, value: selectedWeekStart)
  }

  private var monthNavigationView: some View {
    HStack(spacing: 4) {
      Button {
        navigateMonth(by: -1)
      } label: {
        Image(systemName: "chevron.left")
          .font(.appFont(size: 16, weight: .semibold))
          .foregroundColor(canNavigateMonthBackward ? .textColor : .secondaryTextColor.opacity(0.3))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .disabled(!canNavigateMonthBackward)

      Button {
        showMonthPicker = true
      } label: {
        HStack(spacing: 4) {
          Text(monthDisplayString)
            .font(.appFont(size: 14, weight: .medium))
            .foregroundColor(.textColor)
          Image(systemName: "chevron.up.chevron.down")
            .font(.appFont(size: 10, weight: .medium))
            .foregroundColor(.secondaryTextColor)
        }
        .frame(minWidth: 140)
      }

      Button {
        navigateMonth(by: 1)
      } label: {
        Image(systemName: "chevron.right")
          .font(.appFont(size: 16, weight: .semibold))
          .foregroundColor(canNavigateMonthForward ? .textColor : .secondaryTextColor.opacity(0.3))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .disabled(!canNavigateMonthForward)
    }
    .animation(.springFkingSatifying, value: selectedMonth)
  }

  private var canNavigateWeekBackward: Bool {
    let calendar = Calendar.current
    let prevWeekStart = calendar.date(byAdding: .day, value: -7, to: selectedWeekStart)!
    // Allow backward if the previous week contains at least one day of the current year
    let prevWeekEnd = calendar.date(byAdding: .day, value: 6, to: prevWeekStart)!
    let yearOfPrevWeekEnd = calendar.component(.year, from: prevWeekEnd)
    return yearOfPrevWeekEnd >= currentModeYear
  }

  private var canNavigateWeekForward: Bool {
    let calendar = Calendar.current
    let nextWeek = calendar.date(byAdding: .day, value: 7, to: selectedWeekStart)!
    let yearOfNextWeek = calendar.component(.year, from: nextWeek)
    return yearOfNextWeek <= currentModeYear
  }

  private var canNavigateMonthBackward: Bool {
    selectedMonth > 1
  }

  private var canNavigateMonthForward: Bool {
    selectedMonth < 12
  }

  private func navigateWeek(by offset: Int) {
    let calendar = Calendar.current
    guard let newStart = calendar.date(byAdding: .day, value: offset * 7, to: selectedWeekStart) else { return }
    selectedWeekStart = newStart
    loadWeekData(for: newStart)
  }

  private func navigateMonth(by offset: Int) {
    let newMonth = selectedMonth + offset
    guard newMonth >= 1 && newMonth <= 12 else { return }
    selectedMonth = newMonth
    loadMonthData(for: currentModeYear, month: newMonth)
  }

  private var yearNavigationView: some View {
    HStack(spacing: 4) {
      Button {
        navigateYear(by: -1)
      } label: {
        Image(systemName: "chevron.left")
          .font(.appFont(size: 16, weight: .semibold))
          .foregroundColor(canNavigateYearBackward ? .textColor : .secondaryTextColor.opacity(0.3))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .disabled(!canNavigateYearBackward)

      Button {
        showYearPicker = true
      } label: {
        HStack(spacing: 4) {
          Text(String(selectedYear))
            .font(.appFont(size: 14, weight: .medium))
            .foregroundColor(.textColor)
          Image(systemName: "chevron.up.chevron.down")
            .font(.appFont(size: 10, weight: .medium))
            .foregroundColor(.secondaryTextColor)
        }
        .frame(minWidth: 80)
      }

      Button {
        navigateYear(by: 1)
      } label: {
        Image(systemName: "chevron.right")
          .font(.appFont(size: 16, weight: .semibold))
          .foregroundColor(canNavigateYearForward ? .textColor : .secondaryTextColor.opacity(0.3))
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .disabled(!canNavigateYearForward)
    }
    .animation(.springFkingSatifying, value: selectedYear)
  }

  private var canNavigateYearBackward: Bool {
    selectedYear > earliestYear
  }

  private var canNavigateYearForward: Bool {
    selectedYear < Calendar.current.component(.year, from: Date())
  }

  private func navigateYear(by offset: Int) {
    let newYear = selectedYear + offset
    let currentCalYear = Calendar.current.component(.year, from: Date())
    guard newYear >= earliestYear && newYear <= currentCalYear else { return }
    selectedYear = newYear
    loadYearData(for: newYear)
    // Reset week to first week of the new year
    if let firstOfYear = Calendar.current.date(from: DateComponents(year: newYear, month: 1, day: 1)) {
      selectedWeekStart = computeWeekStart(for: firstOfYear)
      loadWeekData(for: selectedWeekStart)
    }
    // Reset month to January of the new year
    selectedMonth = 1
    loadMonthData(for: newYear, month: 1)
  }

  @ViewBuilder
  private func cardPreview(style: ShareCardStyle, width: CGFloat) -> some View {
    let scale = width / style.previewSize.width
    ZStack {
      if style.isPhotoRoll {
        if let photoRoll, let image = photoRoll.image {
          Image(uiImage: image)
            .resizable()
            .frame(width: style.previewSize.width, height: style.previewSize.width * image.size.height / image.size.width)
            .accessibilityLabel(Text(style.displayName))
            .accessibilityValue(Text(verbatim: photoRoll.accessibilityValue))
        } else if let photoRoll, let pictures = photoRoll.placeholder(
          selected: selectedStyle == style, grid: previews.finished.pictures) {
          let request = photoRoll.request
          cardPreviewContainer(style: style) {
            PhotoRollCard(period: request.period, pictures: pictures,
                          theme: request.theme, locale: request.locale, scheme: request.scheme, watermark: request.watermark)
              .environment(\.colorScheme, request.scheme)
          }
          .accessibilityHidden(true)
        }
      } else if style.isAnimatedStyle {
        // Animated preview with DrawingDisplayView looping
        animatedCardPreview(style: style)
      } else {
        // Use SwiftUI views directly for static previews
        staticCardPreview(style: style)
      }
    }
    .environment(\.shareDoodleChoices, style.hasDoodleChoices ? choices : nil)
    .environment(\.preparedShareDrawings, Set(previews.finished.request?.drawings ?? []))
    .environment(\.shareDoodleHint, ShareDoodleHint.date(
      for: style, selected: selectedStyle, week: weekEntries, month: monthEntries))
    .environment(\.shareCardPictures, previews.selection(for: style, scope: scope).preview.pictures)
    .scaleEffect(scale)
    .frame(width: width, height: style.previewSize.height * scale)
  }

  /// Matches the export pipeline padding/clipping/shadow while scaling to preview size
  @ViewBuilder
  private func cardPreviewContainer<Content: View>(style: ShareCardStyle, @ViewBuilder content: () -> Content) -> some View {
    let padding: CGFloat = 60
    let cornerRadius: CGFloat = 80
    let paddedSize = CGSize(
      width: style.cardSize.width + padding * 2,
      height: style.cardSize.height + padding * 2
    )
    let previewScale = style.previewSize.width / paddedSize.width

    ZStack(alignment: .center) {
      Color.clear

      content()
        .frame(width: style.cardSize.width, height: style.cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .shadow(color: .black.opacity(0.07), radius: 10, x: 0, y: 8)
    }
    .frame(width: paddedSize.width, height: paddedSize.height)
    .scaleEffect(previewScale)
    .frame(width: style.previewSize.width, height: style.previewSize.height)
    .overlay(alignment: .topTrailing) {
      // Mark the Joodle Pro–only wiggly cards for free users. Sit the badge
      // inside the card's top-right corner: the preview frame is padded around
      // the card, so first cross that padding, then add a gap that makes the
      // badge's rounded corner concentric with the card's corner radius
      // (gap = cardCornerRadius − badgeCornerRadius).
      if style.forcesWiggle && !isJoodlePro {
        let badgeCornerRadius: CGFloat = 8
        let cardEdgeInset = padding * previewScale
        let concentricGap = max(cornerRadius * previewScale - badgeCornerRadius, 0)
        PremiumFeatureBadge()
          .padding(.top, cardEdgeInset + concentricGap)
          .padding(.trailing, cardEdgeInset + concentricGap)
      }
    }
  }

  @ViewBuilder
  private func staticCardPreview(style: ShareCardStyle) -> some View {
    // Static styles export a still image, so the wigglypaint boil must not
    // animate here — a wiggling preview would misrepresent the exported PNG.
    // (Animated styles render via animatedCardPreview, which keeps the boil.)
    cardPreviewContainer(style: style) {
      switch mode {
      case .entry(let entry, let date):
        switch style {
        case .minimal:
          MinimalView(entry: entry, date: date, highResDrawing: nil, showWatermark: false)
            .preferredColorScheme(previewColorScheme)
        case .excerpt:
          ExcerptView(entry: entry, date: date, highResDrawing: nil, showWatermark: false)
            .preferredColorScheme(previewColorScheme)
        case .detailed:
          DetailedView(entry: entry, date: date, highResDrawing: nil, showWatermark: false)
            .preferredColorScheme(previewColorScheme)
        case .anniversary:
          AnniversaryView(entry: entry, date: date, highResDrawing: nil, showWatermark: false)
            .preferredColorScheme(previewColorScheme)
        case .dayMoodDoodle:
          MinimalView(entry: entry, date: date, highResDrawing: nil, showWatermark: false, moods: style.moods(from: moodsByDate))
            .preferredColorScheme(previewColorScheme)
        case .dayMoodFace:
          ExcerptView(entry: nil, date: date, highResDrawing: nil, showWatermark: false, moods: style.moods(from: moodsByDate))
            .preferredColorScheme(previewColorScheme)
        default:
          EmptyView()
        }
      case .yearGrid:
        switch style {
        case .yearGridDots:
          YearGridDotsView(year: selectedYear, percentage: displayPercentage, entries: yearEntries, showWatermark: false)
            .preferredColorScheme(previewColorScheme)
        case .yearGridJoodles:
          YearGridJoodlesView(year: selectedYear, percentage: displayPercentage, entries: yearEntries, showWatermark: false)
            .preferredColorScheme(previewColorScheme)
        case .yearGridJoodlesOnly:
          YearGridJoodlesView(year: selectedYear, percentage: displayPercentage, entries: yearEntries, showWatermark: false, showEmptyDots: false)
            .preferredColorScheme(previewColorScheme)
        case .yearMoodDoodles, .yearMoodFaces:
          YearGridJoodlesView(year: selectedYear, percentage: displayPercentage, entries: yearEntries, showWatermark: false, moods: style.moods(from: moodsByDate))
            .preferredColorScheme(previewColorScheme)
        case .weekGrid, .weekMoodDoodles, .weekMoodFaces:
          WeekGridView(
            year: selectedYear,
            weekStartDate: selectedWeekStart,
            startOfWeek: UserPreferences.shared.startOfWeek,
            entries: weekEntries,
            showWatermark: false,
            strokeMultiplier: 1.0,
            moods: style.moods(from: moodsByDate)
          )
          .preferredColorScheme(previewColorScheme)
        case .monthGrid, .monthMoodDoodles, .monthMoodFaces:
          MonthGridView(
            year: selectedYear,
            month: selectedMonth,
            startOfWeek: UserPreferences.shared.startOfWeek,
            entries: monthEntries,
            showWatermark: false,
            strokeMultiplier: 1.0,
            moods: style.moods(from: moodsByDate)
          )
          .preferredColorScheme(previewColorScheme)
        default:
          EmptyView()
        }
      }
    }
    .environment(\.allowsWiggleAnimation, false)
  }

  @ViewBuilder
  private func animatedCardPreview(style: ShareCardStyle) -> some View {
    switch mode {
    case .entry(let entry, let date):
      switch style {
      case .animatedMinimalVideo:
        cardPreviewContainer(style: style) {
          AnimatedMinimalCardView(
            entry: entry,
            drawingImage: nil,
            cardSize: style.cardSize,
            showWatermark: false, animateDrawing: !isExportingAnimated,
            looping: !isExportingAnimated
          )
          .preferredColorScheme(previewColorScheme)
        }
      case .animatedExcerptVideo:
        cardPreviewContainer(style: style) {
          AnimatedExcerptCardView(
            entry: entry,
            date: date,
            drawingImage: nil,
            cardSize: style.cardSize,
            showWatermark: false, animateDrawing: !isExportingAnimated,
            looping: !isExportingAnimated
          )
          .preferredColorScheme(previewColorScheme)
        }
      case .animatedWigglyMinimalVideo:
        cardPreviewContainer(style: style) {
          // Wiggly styles boil a fully-drawn doodle — no draw-in replay.
          AnimatedMinimalCardView(
            entry: entry,
            drawingImage: nil,
            cardSize: style.cardSize,
            showWatermark: false, animateDrawing: false,
            looping: false
          )
          .environment(\.forcesWiggleAnimation, true)
          .preferredColorScheme(previewColorScheme)
        }
      case .animatedWigglyExcerptVideo:
        cardPreviewContainer(style: style) {
          // Wiggly styles boil a fully-drawn doodle — no draw-in replay.
          AnimatedExcerptCardView(
            entry: entry,
            date: date,
            drawingImage: nil,
            cardSize: style.cardSize,
            showWatermark: false, animateDrawing: false,
            looping: false
          )
          .environment(\.forcesWiggleAnimation, true)
          .preferredColorScheme(previewColorScheme)
        }
      default:
        EmptyView()
      }
    case .yearGrid:
      // Animated styles not available for year grid
      EmptyView()
    }
  }

  // MARK: - Page Indicator Progress

  /// Duration of the exported video for the current entry, derived from the same
  /// stroke-timing the renderer uses (capped at `maxDuration`). 0 when there is
  /// no drawing to animate.
  private var entryVideoDuration: TimeInterval {
    guard case .entry(let entry, _) = mode,
          let drawingData = entry?.drawingData, !drawingData.isEmpty else {
      return 0
    }
    let paths = DrawingPathCache.shared.getPathsWithMetadata(for: drawingData)
    guard !paths.isEmpty else { return 0 }
    return DrawingAnimationConfig.video.calculateStrokeTiming(for: paths).totalDuration
  }

  /// Pill fill (0...1) for the active page at a given clock time. Loops over the
  /// video duration. Draw-in styles ease to match the preview's easeOut replay;
  /// wiggly styles have no draw-in, so their boil video reads as linear time. 0
  /// for static-image styles (the indicator renders them as a dot).
  private func pageIndicatorProgress(at date: Date) -> Double {
    guard selectedStyle.isVideoStyle else { return 0 }
    let duration = entryVideoDuration
    guard duration > 0 else { return 0 }
    let t = date.timeIntervalSince(pageProgressEpoch).truncatingRemainder(dividingBy: duration) / duration
    // easeOut: 1 - (1 - t)^2 — mirrors DrawingDisplayView's draw-in curve.
    return selectedStyle.forcesWiggle ? t : 1 - pow(1 - t, 2)
  }

  static func includesWatermark(premium: Bool, enabled: Bool) -> Bool {
    !premium || enabled
  }

  private var exportWatermark: Bool {
    Self.includesWatermark(premium: isJoodlePro, enabled: UserPreferences.shared.shareCardWatermarkEnabled)
  }

  private func prepareAndPresentShareSheet(with image: UIImage, watermark: Bool) {
    isSharing = true
    Task.detached {
      let itemToShare: Any
      if let pngData = image.pngData() {
        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "Joodle-\(UUID().uuidString).png"
        let fileURL = tempDir.appendingPathComponent(fileName)
        do {
          try pngData.write(to: fileURL)
          itemToShare = fileURL
        } catch {
          itemToShare = image
        }
      } else {
        itemToShare = image
      }

      await MainActor.run {
        // Track static image share completed
        AnalyticsManager.shared.trackShareCardShared(
          style: self.selectedStyle.rawValue,
          format: "image",
          includesWatermark: watermark,
          colorScheme: self.previewColorScheme == .dark ? "dark" : "light"
        )

        isSharing = false
        shareItem = ShareItem(items: [itemToShare])
      }
    }
  }

  private func prepareAndPresentShareSheet(with fileURL: URL, watermark: Bool) {
    // Track animated share completed
    let format = selectedStyle.isVideoStyle ? "video" : "gif"
    AnalyticsManager.shared.trackShareCardShared(
      style: selectedStyle.rawValue,
      format: format,
      includesWatermark: watermark,
      colorScheme: previewColorScheme == .dark ? "dark" : "light"
    )

    isSharing = false
    isExportingAnimated = false
    exportProgress = 0.0
    shareItem = ShareItem(items: [fileURL])
  }

  private func shareCard(pictures: ShareCardPictures, rollImage: UIImage?) {
    // Wiggly cards are Joodle Pro–only — route free users to the paywall.
    guard !selectedStyleRequiresPro else {
      showPaywall = true
      return
    }
    guard shareItem == nil, !isExportingAnimated else { return }

    let watermarkSetting = exportWatermark

    // Handle animated exports
    if selectedStyle.isAnimatedStyle {
      shareAnimatedCard(watermarkSetting: watermarkSetting, pictures: pictures)
      return
    }

    // Render the view directly to image
    isSharing = true

    // Capture values needed for background rendering
    let style = selectedStyle
    let colorScheme = previewColorScheme
    
    // Capture week/month/year state for background rendering
    let capturedYear = selectedYear
    let capturedWeekStart = selectedWeekStart
    let capturedMonth = selectedMonth
    let gridEntries = choices.entries(for: style, week: weekEntries, month: monthEntries).map { $0.shareCopy }
    let capturedStartOfWeek = UserPreferences.shared.startOfWeek
    let capturedMoods = selectedStyle.moods(from: moodsByDate)

    Task.detached { [mode = mode.shareCopy, yearEntries, displayPercentage] in
      // Render on background thread
      let image = await Self.renderCardToImageBackground(
        mode: mode,
        style: style,
        watermarkSetting: watermarkSetting,
        colorScheme: colorScheme,
        yearEntries: yearEntries,
        displayPercentage: displayPercentage,
        selectedYear: capturedYear,
        weekStartDate: capturedWeekStart,
        gridEntries: gridEntries,
        selectedMonth: capturedMonth,
        startOfWeek: capturedStartOfWeek,
        moods: capturedMoods,
        pictures: pictures, rollImage: rollImage
      )

      await MainActor.run {
        if let image = image {
          self.prepareAndPresentShareSheet(with: image, watermark: watermarkSetting)
        } else {
          self.isSharing = false
        }
      }
    }
  }
  
  @MainActor
  static func renderCardToImageBackground(
    mode: ShareCardMode,
    style: ShareCardStyle,
    watermarkSetting: Bool,
    colorScheme: ColorScheme,
    yearEntries: [ShareCardDayEntry],
    displayPercentage: Double?,
    selectedYear: Int = Calendar.current.component(.year, from: Date()),
    weekStartDate: Date = Date(),
    gridEntries: [DayEntry] = [],
    selectedMonth: Int = 1,
    startOfWeek: String = "sunday",
    moods: WidgetMoods? = nil,
    pictures: ShareCardPictures, rollImage: UIImage?
  ) -> UIImage? {
    if let rollImage { return rollImage }
    switch mode {
    case .entry(let entry, let date):
      return ShareCardRenderer.shared.renderCard(
        style: style,
        entry: entry,
        date: date,
        moods: moods,
        pictures: pictures,
        colorScheme: colorScheme,
        showWatermark: watermarkSetting
      )
    case .yearGrid:
      if style.isWeekStyle {
        return ShareCardRenderer.shared.renderWeekGridCard(
          style: style,
          year: selectedYear,
          weekStartDate: weekStartDate,
          startOfWeek: startOfWeek,
          entries: gridEntries,
          moods: moods,
          pictures: pictures,
          colorScheme: colorScheme,
          showWatermark: watermarkSetting
        )
      } else if style.isMonthStyle {
        return ShareCardRenderer.shared.renderMonthGridCard(
          style: style,
          year: selectedYear,
          month: selectedMonth,
          startOfWeek: startOfWeek,
          entries: gridEntries,
          moods: moods,
          pictures: pictures,
          colorScheme: colorScheme,
          showWatermark: watermarkSetting
        )
      }
      return ShareCardRenderer.shared.renderYearGridCard(
        style: style,
        year: selectedYear,
        percentage: displayPercentage,
        entries: yearEntries,
        moods: moods,
        colorScheme: colorScheme,
        showWatermark: watermarkSetting
      )
    }
  }

  private func shareToInstagram(pictures: ShareCardPictures, rollImage: UIImage?) {
    // Wiggly cards are Joodle Pro–only — route free users to the paywall.
    guard !selectedStyleRequiresPro else {
      showPaywall = true
      return
    }
    guard !isSharing, !isSharingToInstagram, !isExportingAnimated else { return }

    let watermarkSetting = exportWatermark

    if selectedStyle.isAnimatedStyle {
      shareAnimatedToInstagram(watermarkSetting: watermarkSetting, pictures: pictures)
      return
    }

    isSharingToInstagram = true

    let style = selectedStyle
    let colorScheme = previewColorScheme
    let capturedYear = selectedYear
    let capturedWeekStart = selectedWeekStart
    let capturedMonth = selectedMonth
    let gridEntries = choices.entries(for: style, week: weekEntries, month: monthEntries).map { $0.shareCopy }
    let capturedStartOfWeek = UserPreferences.shared.startOfWeek
    let capturedMoods = selectedStyle.moods(from: moodsByDate)

    Task.detached { [mode = mode.shareCopy, yearEntries, displayPercentage] in
      let image = await Self.renderCardToImageBackground(
        mode: mode,
        style: style,
        watermarkSetting: watermarkSetting,
        colorScheme: colorScheme,
        yearEntries: yearEntries,
        displayPercentage: displayPercentage,
        selectedYear: capturedYear,
        weekStartDate: capturedWeekStart,
        gridEntries: gridEntries,
        selectedMonth: capturedMonth,
        startOfWeek: capturedStartOfWeek,
        moods: capturedMoods,
        pictures: pictures, rollImage: rollImage
      )

      await MainActor.run {
        isSharingToInstagram = false
        guard let image = image else { return }

        AnalyticsManager.shared.trackShareCardShared(
          style: style.rawValue,
          format: "instagram_stories",
          includesWatermark: watermarkSetting,
          colorScheme: colorScheme == .dark ? "dark" : "light"
        )

        InstagramShareHelper.shareToStories(
          backgroundImage: image,
          isDarkMode: colorScheme == .dark
        )
      }
    }
  }

  private func shareAnimatedToInstagram(watermarkSetting: Bool, pictures: ShareCardPictures) {
    guard case .entry(let entry, let date) = mode else { return }
    guard selectedStyle.isVideoStyle else { return }

    isExportingAnimated = true
    exportProgress = 0.0

    let style = selectedStyle
    let colorScheme = previewColorScheme

    Task.detached { [entry = entry?.shareCopy] in
      let fileURL = await Self.exportVideo(failed: $exportFailed) {
        try await ShareCardRenderer.shared.renderAnimatedVideo(
          style: style,
          entry: entry,
          date: date,
          colorScheme: colorScheme,
          showWatermark: watermarkSetting,
          pictures: pictures,
          progressCallback: { progress in
            Task { @MainActor in
              self.exportProgress = progress
            }
          }
        )
      }

      await MainActor.run {
        self.isExportingAnimated = false
        self.exportProgress = 0.0
        guard let fileURL = fileURL else { return }

        AnalyticsManager.shared.trackShareCardShared(
          style: style.rawValue,
          format: "instagram_stories_video",
          includesWatermark: watermarkSetting,
          colorScheme: colorScheme == .dark ? "dark" : "light"
        )

        InstagramShareHelper.shareToStories(backgroundVideo: fileURL)
      }
    }
  }

  private func shareAnimatedCard(watermarkSetting: Bool, pictures: ShareCardPictures) {
    guard case .entry(let entry, let date) = mode else { return }

    isExportingAnimated = true
    exportProgress = 0.0

    // Capture values for background rendering
    let style = selectedStyle
    let colorScheme = previewColorScheme

    Task.detached { [entry = entry?.shareCopy] in
      let fileURL = await Self.exportVideo(failed: $exportFailed) {
        try await ShareCardRenderer.shared.renderAnimatedVideo(
          style: style,
          entry: entry,
          date: date,
          colorScheme: colorScheme,
          showWatermark: watermarkSetting,
          pictures: pictures,
          progressCallback: { progress in
            Task { @MainActor in
              self.exportProgress = progress
            }
          }
        )
      }

      await MainActor.run {
        if let fileURL = fileURL {
          self.prepareAndPresentShareSheet(with: fileURL, watermark: watermarkSetting)
        } else {
          self.isExportingAnimated = false
          self.exportProgress = 0.0
        }
      }
    }
  }

  /// Return the rendered video, or set `failed` and return `nil`.
  nonisolated static func exportVideo(failed: Binding<Bool>, render: () async throws -> URL?) async -> URL? {
    do {
      if let url = try await render() { return url }
    } catch {
      print("Failed to export animated card: \(error)")
    }
    await MainActor.run { failed.wrappedValue = true }
    return nil
  }
}

// MARK: - Convenience initializers

extension ShareCardSelectorView {
  /// Create a selector for `entry` on `date`, with grids on `date`'s year.
  init(entry: DayEntry?, date: Date) {
    self.day = (entry, date)
    self.initialYear = Calendar.current.component(.year, from: date)
    _scope = State(initialValue: .opening(hasDay: true))
    _selectedStyle = State(initialValue: ShareCardStyle.dayStyles(for: entry, isFuture: false).first ?? .minimal)
  }

  /// Create a selector for `year`'s grids.
  init(year: Int) {
    self.day = nil
    self.initialYear = year
    _scope = State(initialValue: .opening(hasDay: false))
    _selectedStyle = State(initialValue: ShareCardScope.year.gridStyles.first ?? .yearGridDots)
  }
}

extension ShareCardScope {
  /// Return the scopes the sheet offers: `.day` only when `hasDay`.
  static func available(hasDay: Bool) -> [ShareCardScope] {
    hasDay ? allCases : [.week, .month, .year]
  }

  /// Return the scope the sheet opens on: `.day` when `hasDay`, else `.year`.
  static func opening(hasDay: Bool) -> ShareCardScope {
    hasDay ? .day : .year
  }

  /// Grid card styles for this scope; empty for `.day`, whose styles depend on the entry.
  var gridStyles: [ShareCardStyle] {
    switch self {
    case .day: return []
    case .week: return ShareCardStyle.weekGridStyles
    case .month: return ShareCardStyle.monthGridStyles
    case .year: return ShareCardStyle.yearGridStyles
    }
  }

  /// The style whose pictures the still previews of this scope share.
  var pictureStyle: ShareCardStyle {
    gridStyles.first ?? .minimal
  }

  var title: LocalizedStringKey {
    switch self {
    case .day: return "Day"
    case .week: return "Week"
    case .month: return "Month"
    case .year: return "Year"
    }
  }
}

// Helper struct for sheet presentation
struct ShareItem: Identifiable {
  let id = UUID()
  let items: [Any]
}

private extension View {
  /// Present as a page-sized sheet on iOS 18 and later; earlier systems keep the default size.
  @ViewBuilder
  func pageSizedPresentation() -> some View {
    if #available(iOS 18.0, *) {
      presentationSizing(.page)
    } else {
      self
    }
  }
}

// UIKit ShareSheet wrapper
struct ShareSheet: UIViewControllerRepresentable {
  let items: [Any]

  func makeUIViewController(context: Context) -> UIActivityViewController {
    let controller = UIActivityViewController(
      activityItems: items,
      applicationActivities: nil
    )
    return controller
  }

  func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#Preview("Entry Mode") {
  ShareCardSelectorView(
    entry: DayEntry(
      body: "Today was an incredible day filled with new experiences and wonderful moments!",
      createdAt: Date(),
      drawingData: createMockDrawingData()
    ),
    date: Date()
  )
}

#Preview("Year Grid Mode") {
  ShareCardSelectorView(year: 2025)
}
