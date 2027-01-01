//
//  ShareCardStyle.swift
//  Joodle
//
//  Created by Li Yuxuan on 10/8/25.
//

import Foundation

enum ShareCardStyle: String, CaseIterable, Identifiable {
  case minimal = "Minimal"
  case excerpt = "Excerpt"
  case detailed = "Detailed"
  case anniversary = "Anniversary"
  // Week & Month grid styles
  case weekGrid = "Week Grid"
  case monthGrid = "Month Grid"
  case weekPhotoRoll = "Week Photo Roll"
  case monthPhotoRoll = "Month Photo Roll"
  case yearGridDots = "Year Grid"
  case yearGridJoodles = "Year Grid with Joodles"
  case yearGridJoodlesOnly = "Year Grid with Joodles Only"
  // Mood versions of the day and grid styles
  case dayMoodDoodle = "Day Colored by Mood"
  case dayMoodFace = "Day Mood Face"
  case weekMoodDoodles = "Week Grid Colored by Mood"
  case weekMoodFaces = "Week Grid Mood Faces"
  case monthMoodDoodles = "Month Grid Colored by Mood"
  case monthMoodFaces = "Month Grid Mood Faces"
  case yearMoodDoodles = "Year Grid Colored by Mood"
  case yearMoodFaces = "Year Grid Mood Faces"
  // Animated styles
  case animatedMinimalVideo = "Minimal Video"
  case animatedExcerptVideo = "Excerpt Video"
  // Wiggly animated styles — always boil, regardless of the experimental preference
  case animatedWigglyMinimalVideo = "Wiggly Minimal"
  case animatedWigglyExcerptVideo = "Wiggly Excerpt"

  var id: String { rawValue }

  /// Deprecated, do not use
  var icon: String {
    switch self {
    case .minimal, .excerpt, .detailed, .anniversary, .dayMoodDoodle, .dayMoodFace:
      return "photo.on.rectangle"
    case .weekGrid, .monthGrid, .weekPhotoRoll, .monthPhotoRoll, .yearGridDots, .yearGridJoodles, .yearGridJoodlesOnly,
         .weekMoodDoodles, .weekMoodFaces, .monthMoodDoodles, .monthMoodFaces, .yearMoodDoodles, .yearMoodFaces:
      return "calendar"
    case .animatedMinimalVideo, .animatedExcerptVideo, .animatedWigglyMinimalVideo, .animatedWigglyExcerptVideo:
      return "video.fill"
    }
  }

  var displayName: LocalizedStringResource {
    switch self {
    case .minimal:
      return "Minimal"
    case .excerpt:
      return "Excerpt"
    case .detailed:
      return "Detailed"
    case .anniversary:
      return "Anniversary"
    case .weekGrid:
      return "Week Grid"
    case .monthGrid:
      return "Month Grid"
    case .weekPhotoRoll, .monthPhotoRoll:
      return "Photo Roll"
    case .yearGridDots:
      return "Year Grid"
    case .yearGridJoodles:
      return "Year Grid with Joodles"
    case .yearGridJoodlesOnly:
      return "Year Grid with Joodles Only"
    case .dayMoodDoodle:
      return "Doodle colored by mood"
    case .dayMoodFace:
      return "Mood face"
    case .weekMoodDoodles, .monthMoodDoodles, .yearMoodDoodles:
      return "Doodles colored by mood"
    case .weekMoodFaces, .monthMoodFaces, .yearMoodFaces:
      return "Mood faces"
    case .animatedMinimalVideo:
      return "Minimal Video"
    case .animatedExcerptVideo:
      return "Excerpt Video"
    case .animatedWigglyMinimalVideo:
      return "Wiggly Minimal"
    case .animatedWigglyExcerptVideo:
      return "Wiggly Excerpt"
    }
  }

  var description: LocalizedStringResource {
    switch self {
    case .minimal:
      return "Doodle only"
    case .excerpt:
      return "Doodle & note snippet"
    case .detailed:
      return "Doodle & more note"
    case .anniversary:
      return "Doodle and countdown"
    case .yearGridDots:
      return "Year progress with dots"
    case .yearGridJoodles:
      return "Year progress with doodles"
    case .yearGridJoodlesOnly:
      return "Year progress with doodles only"
    case .weekGrid:
      return "Your week in doodles"
    case .monthGrid:
      return "Your month in doodles"
    case .weekPhotoRoll:
      return "Your week on film"
    case .monthPhotoRoll:
      return "Your month on film"
    case .dayMoodDoodle:
      return "Your doodle in the color of the day’s mood"
    case .dayMoodFace:
      return "A face for the day’s mood"
    case .weekMoodDoodles, .monthMoodDoodles, .yearMoodDoodles:
      return "Each doodle in the color of its day’s mood"
    case .weekMoodFaces, .monthMoodFaces, .yearMoodFaces:
      return "A face for each day’s mood"
    case .animatedMinimalVideo:
      return "Animated doodle"
    case .animatedExcerptVideo:
      return "Animated doodle & note snippet"
    case .animatedWigglyMinimalVideo:
      return "Wiggly doodle"
    case .animatedWigglyExcerptVideo:
      return "Wiggly doodle & note snippet"
    }
  }

  /// Whether this style requires year data instead of single day entry
  var isYearGridStyle: Bool {
    switch self {
    case .yearGridDots, .yearGridJoodles, .yearGridJoodlesOnly, .yearMoodDoodles, .yearMoodFaces:
      return true
    default:
      return false
    }
  }

  var isPhotoRoll: Bool { self == .weekPhotoRoll || self == .monthPhotoRoll }

  /// Whether this style is a week grid style
  var isWeekStyle: Bool {
    self == .weekPhotoRoll || Self.weekGridStyles.contains(self)
  }

  /// Whether this style is a month grid style
  var isMonthStyle: Bool {
    self == .monthPhotoRoll || Self.monthGridStyles.contains(self)
  }

  /// What a style shows for a day.
  var moodDisplay: WidgetMoodDisplay {
    switch self {
    case .dayMoodDoodle, .weekMoodDoodles, .monthMoodDoodles, .yearMoodDoodles:
      return .coloredDoodles
    case .dayMoodFace, .weekMoodFaces, .monthMoodFaces, .yearMoodFaces:
      return .faces
    default:
      return .doodles
    }
  }

  /// Return the moods this style shows, or `nil` when it shows plain doodles.
  func moods(from moodsByDate: [String: Mood], today: String = CalendarDate.today().dateString) -> WidgetMoods? {
    moodDisplay == .doodles ? nil : WidgetMoods(display: moodDisplay, moodsByDate: moodsByDate, today: today)
  }

  /// Whether this style is an animated export (GIF or Video)
  var isAnimatedStyle: Bool {
    switch self {
    case .animatedMinimalVideo, .animatedExcerptVideo, .animatedWigglyMinimalVideo, .animatedWigglyExcerptVideo:
      return true
    default:
      return false
    }
  }

  /// Whether this style exports as Video
  var isVideoStyle: Bool {
    switch self {
    case .animatedMinimalVideo, .animatedExcerptVideo, .animatedWigglyMinimalVideo, .animatedWigglyExcerptVideo:
      return true
    default:
      return false
    }
  }

  /// Whether this style always boils the strokes, regardless of the experimental
  /// `enableWigglyStrokes` preference. The dedicated wiggly video styles do; the
  /// plain video styles only wiggle when the preference is on.
  var forcesWiggle: Bool {
    switch self {
    case .animatedWigglyMinimalVideo, .animatedWigglyExcerptVideo:
      return true
    default:
      return false
    }
  }

  /// Whether this style includes excerpt text
  var includesExcerpt: Bool {
    switch self {
    case .excerpt, .detailed, .animatedExcerptVideo, .animatedWigglyExcerptVideo:
      return true
    default:
      return false
    }
  }

  /// Styles for sharing a single day without its mood (static images)
  static var entryStyles: [ShareCardStyle] {
    [.minimal, .excerpt, .detailed, .anniversary]
  }

  /// Styles for year grid sharing
  static var yearGridStyles: [ShareCardStyle] {
    [.yearGridDots, .yearGridJoodles, .yearGridJoodlesOnly, .yearMoodDoodles, .yearMoodFaces]
  }

  /// Styles for week grid sharing
  static var weekGridStyles: [ShareCardStyle] {
    [.weekGrid, .weekMoodDoodles, .weekMoodFaces]
  }

  /// Styles for month grid sharing
  static var monthGridStyles: [ShareCardStyle] {
    [.monthGrid, .monthMoodDoodles, .monthMoodFaces]
  }

  /// Animated styles for entry sharing
  static var animatedStyles: [ShareCardStyle] {
    [.animatedMinimalVideo, .animatedExcerptVideo, .animatedWigglyMinimalVideo, .animatedWigglyExcerptVideo]
  }

  /// Mood styles for sharing a single day
  static var dayMoodStyles: [ShareCardStyle] {
    [.dayMoodDoodle, .dayMoodFace]
  }

  /// All styles for sharing a single day
  static var allEntryStyles: [ShareCardStyle] {
    entryStyles + animatedStyles + dayMoodStyles
  }

  /// Return the styles for sharing a day. A day with no `entry` has only a mood to show.
  static func dayStyles(for entry: DayEntry?, isFuture: Bool) -> [ShareCardStyle] {
    guard let entry else { return [.dayMoodFace] }
    let hasDrawing = entry.drawingData?.isEmpty == false
    return allEntryStyles.filter { style in
      switch style {
      case .anniversary: isFuture
      case .dayMoodDoodle: hasDrawing
      default: hasDrawing || !style.isAnimatedStyle
      }
    }
  }

  /// Size for the actual share card, this is the dimension of the image/video saved.
  var cardSize: CGSize {
    switch self {
    case .weekGrid, .weekMoodDoodles, .weekMoodFaces, .weekPhotoRoll:
      return CGSize(width: 1080, height: 540)
    case .animatedMinimalVideo, .animatedExcerptVideo, .animatedWigglyMinimalVideo, .animatedWigglyExcerptVideo:
      return CGSize(width: 1080, height: 1080)
    default:
      return CGSize(width: 1080, height: 1080)
    }
  }

  /// The side of a drawing on this card, in pixels. Week and month cells start
  /// between two pixels, so their drawings are about twice as large as the cell.
  var drawingPixels: Int {
    switch self {
    case .excerpt, .anniversary, .animatedExcerptVideo, .animatedWigglyExcerptVideo:
      return 600
    case .detailed:
      return 200
    case .weekGrid, .weekMoodDoodles, .weekMoodFaces, .monthGrid, .monthMoodDoodles, .monthMoodFaces:
      return 256
    default:
      return 800
    }
  }

  /// The width of a line on a photo in canvas units. The small cells take the lines of the calendar.
  var photoLineWidth: CGFloat {
    isWeekStyle || isMonthStyle ? PhotoThumbnail.Size.calendar.lineWidth : DOODLE_LINE_WIDTH
  }

  /// Return the days whose photos this card shows. A year is too small for photos.
  func photoEntries(day: DayEntry?, week: [DayEntry], month: [DayEntry]) -> [DayEntry] {
    if moodDisplay == .faces || isYearGridStyle || isPhotoRoll { return [] }
    if isWeekStyle { return week }
    if isMonthStyle { return month }
    return [day].compactMap { $0 }
  }

  /// Size for the preview in the carousel, this is the display size on device
  var previewSize: CGSize {
    switch self {
    case .weekGrid, .weekMoodDoodles, .weekMoodFaces, .weekPhotoRoll:
      return CGSize(width: 300, height: 150)
    default:
      return CGSize(width: 300, height: 300)
    }
  }

  /// Animation configuration for this style
  var animationConfig: DrawingAnimationConfig {
    switch self {
    case .animatedMinimalVideo, .animatedExcerptVideo, .animatedWigglyMinimalVideo, .animatedWigglyExcerptVideo:
      return .video
    default:
      return .default
    }
  }
}
