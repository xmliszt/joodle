//
//  LayoutTuning.swift
//  Joodle
//
//  Live overrides for `LayoutSpec`, driven by the Layout Lab. One token table
//  describes each tunable: which spec field it drives and how the drawer
//  controls it. The drawer, the copied hand-off block and the resolver tests
//  all read that table, so adding a token is one case here.
//

import StoreKit
import SwiftUI

enum LayoutToken: String, CaseIterable, Identifiable {
  case headerHeight
  case gridHorizontalPadding
  case gridMaxWidth
  case yearModeColumns
  case splitAxis
  case splitDefaultPosition
  case splitExpandedPosition
  case splitDismissPosition
  case canvasContainerInsetWithoutIsland
  case canvasContainerContentPadding
  case canvasContainerMaxWidth
  case canvasContainerFloatingCornerRadius
  case canvasDisplayMaxSide
  case edgeControlBottomInset
  case shutterBottomInset
  case moveBarBottomInset
  case cornerButtonMinInset
  case transitionResponse
  case transitionDampingFraction

  enum Group: String, CaseIterable, Identifiable {
    case split = "Split"
    case grid = "Grid"
    case canvas = "Canvas"
    case overlays = "Overlays"
    case motion = "Motion"

    var id: String { rawValue }

    var tokens: [LayoutToken] {
      LayoutToken.allCases.filter { $0.control.group == self }
    }
  }

  struct Control {
    enum Kind {
      case slider
      /// Stacked (0) or side by side (1); the drawer shows a segmented picker.
      case axis
    }

    let range: ClosedRange<Double>
    let step: Double
    let group: Group
    var kind: Kind = .slider
  }

  var id: String { rawValue }

  /// The `LayoutSpec` field this token drives. Also its name in the copied
  /// hand-off block, so the two can never drift apart.
  var keyPath: WritableKeyPath<LayoutSpec, CGFloat> {
    switch self {
    case .headerHeight: \.headerHeight
    case .gridHorizontalPadding: \.gridHorizontalPadding
    case .gridMaxWidth: \.gridMaxWidth
    case .yearModeColumns: \.yearModeColumns
    case .splitAxis: \.splitAxisValue
    case .splitDefaultPosition: \.splitDefaultPosition
    case .splitExpandedPosition: \.splitExpandedPosition
    case .splitDismissPosition: \.splitDismissPosition
    case .canvasContainerInsetWithoutIsland: \.canvasContainerInsetWithoutIsland
    case .canvasContainerContentPadding: \.canvasContainerContentPadding
    case .canvasContainerMaxWidth: \.canvasContainerMaxWidth
    case .canvasContainerFloatingCornerRadius: \.canvasContainerFloatingCornerRadius
    case .canvasDisplayMaxSide: \.canvasDisplayMaxSide
    case .edgeControlBottomInset: \.edgeControlBottomInset
    case .shutterBottomInset: \.shutterBottomInset
    case .moveBarBottomInset: \.moveBarBottomInset
    case .cornerButtonMinInset: \.cornerButtonMinInset
    case .transitionResponse: \.transitionResponse
    case .transitionDampingFraction: \.transitionDampingFraction
    }
  }

  /// Ranges sit well past any plausible answer, so hitting a slider's end
  /// means the range was wrong, not that the value is right.
  var control: Control {
    switch self {
    case .headerHeight: Control(range: 40...200, step: 2, group: .split)
    case .splitAxis: Control(range: 0...1, step: 1, group: .split, kind: .axis)
    case .splitDefaultPosition: Control(range: 0.2...0.8, step: 0.01, group: .split)
    case .splitExpandedPosition: Control(range: 0.05...0.45, step: 0.01, group: .split)
    case .splitDismissPosition: Control(range: 0.4...0.95, step: 0.01, group: .split)
    case .gridHorizontalPadding: Control(range: 0...240, step: 2, group: .grid)
    case .gridMaxWidth: Control(range: 0...1200, step: 10, group: .grid)
    case .yearModeColumns: Control(range: 8...40, step: 1, group: .grid)
    case .canvasContainerInsetWithoutIsland: Control(range: 0...60, step: 1, group: .canvas)
    case .canvasContainerContentPadding: Control(range: 0...32, step: 1, group: .canvas)
    case .canvasContainerMaxWidth: Control(range: 0...900, step: 10, group: .canvas)
    case .canvasContainerFloatingCornerRadius: Control(range: 0...80, step: 1, group: .canvas)
    case .canvasDisplayMaxSide: Control(range: 0...900, step: 8, group: .canvas)
    case .edgeControlBottomInset: Control(range: 0...240, step: 2, group: .overlays)
    case .shutterBottomInset: Control(range: 0...160, step: 2, group: .overlays)
    case .moveBarBottomInset: Control(range: 0...160, step: 2, group: .overlays)
    case .cornerButtonMinInset: Control(range: 30...160, step: 2, group: .overlays)
    case .transitionResponse: Control(range: 0.1...1.0, step: 0.01, group: .motion)
    case .transitionDampingFraction: Control(range: 0.3...1.0, step: 0.01, group: .motion)
    }
  }

  var label: String {
    switch self {
    case .headerHeight: "Header height"
    case .gridHorizontalPadding: "Grid side padding"
    case .gridMaxWidth: "Grid max width (0 = none)"
    case .yearModeColumns: "Year-view columns"
    case .splitAxis: "Split axis"
    case .splitDefaultPosition: "Split default"
    case .splitExpandedPosition: "Split expanded"
    case .splitDismissPosition: "Split dismiss"
    case .canvasContainerInsetWithoutIsland: "Container inset (no island)"
    case .canvasContainerContentPadding: "Container content padding"
    case .canvasContainerMaxWidth: "Container max width (0 = span)"
    case .canvasContainerFloatingCornerRadius: "Container floating radius"
    case .canvasDisplayMaxSide: "Canvas max side (0 = 342)"
    case .edgeControlBottomInset: "Edge controls bottom"
    case .shutterBottomInset: "Shutter bottom"
    case .moveBarBottomInset: "Move bar bottom"
    case .cornerButtonMinInset: "Corner button min inset"
    case .transitionResponse: "Transition response (s)"
    case .transitionDampingFraction: "Transition damping"
    }
  }

  /// Whole numbers print bare; fractions (split positions) keep two places.
  static func format(_ value: Double) -> String {
    value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.2f", value)
  }

  /// The Swift source for `value` in an assignment to this token's spec field.
  func swiftLiteral(_ value: Double) -> String {
    switch control.kind {
    case .slider: return Self.format(value)
    case .axis: return value >= 0.5 ? ".horizontal" : ".vertical"
    }
  }

  /// The spec field the copied block assigns. Numeric tokens name themselves;
  /// the axis token writes the enum field rather than its numeric shadow.
  var swiftFieldName: String {
    self == .splitAxis ? "splitAxis" : rawValue
  }
}

@Observable
final class LayoutTuning {
  static var active: LayoutTuning? {
#if DEBUG
    debug
#else
    testFlightStore(for: AppEnvironment.verifiedAppTransactionEnvironment)
#endif
  }

  private static let debug = LayoutTuning()
  private static let testFlight = LayoutTuning(keyPrefix: "layoutLab.testFlight")

  static func testFlightStore(for verifiedEnvironment: AppStore.Environment?) -> LayoutTuning? {
    guard verifiedEnvironment == .sandbox else { return nil }
    return testFlight
  }

  static let candidateSlots = ["A", "B", "C"]

  /// Token overrides per layout class. Empty means "whatever the resolver says".
  private(set) var overrides: [LayoutClass: [LayoutToken: Double]] = [:]
  /// Saved candidates per class, keyed by slot, for back-to-back comparison.
  private(set) var candidates: [LayoutClass: [String: [LayoutToken: Double]]] = [:]
  /// The slot the current overrides were last loaded from or saved to.
  private(set) var activeCandidate: [LayoutClass: String] = [:]
  /// Whether the token drawer floats over the live app.
  var overlayVisible = false

  private let defaults: UserDefaults?
  private let overridesKey: String
  private let candidatesKey: String

  /// Pass `nil` to keep a store in memory only (tests).
  init(defaults: UserDefaults? = .standard, keyPrefix: String = "layoutLab") {
    self.defaults = defaults
    overridesKey = "\(keyPrefix).overrides"
    candidatesKey = "\(keyPrefix).candidates"
    load()
  }

  // MARK: - Reading

  func value(of token: LayoutToken, for layoutClass: LayoutClass, resolved: LayoutSpec) -> Double {
    overrides[layoutClass]?[token] ?? Double(resolved[keyPath: token.keyPath])
  }

  func isOverridden(_ token: LayoutToken, for layoutClass: LayoutClass) -> Bool {
    overrides[layoutClass]?[token] != nil
  }

  func overrideCount(for layoutClass: LayoutClass) -> Int {
    overrides[layoutClass]?.count ?? 0
  }

  /// The resolved spec with this class's overrides laid on top.
  func apply(_ spec: LayoutSpec, for layoutClass: LayoutClass) -> LayoutSpec {
    guard let classOverrides = overrides[layoutClass], !classOverrides.isEmpty else { return spec }
    var tuned = spec
    for (token, value) in classOverrides {
      tuned[keyPath: token.keyPath] = CGFloat(value)
    }
    return tuned
  }

  // MARK: - Writing

  func set(_ token: LayoutToken, to value: Double, for layoutClass: LayoutClass) {
    overrides[layoutClass, default: [:]][token] = value
    persist()
  }

  func clear(_ token: LayoutToken, for layoutClass: LayoutClass) {
    overrides[layoutClass]?[token] = nil
    if overrides[layoutClass]?.isEmpty == true { overrides[layoutClass] = nil }
    persist()
  }

  func reset(_ layoutClass: LayoutClass) {
    overrides[layoutClass] = nil
    activeCandidate[layoutClass] = nil
    persist()
  }

  // MARK: - Candidates

  func hasCandidate(_ slot: String, for layoutClass: LayoutClass) -> Bool {
    candidates[layoutClass]?[slot] != nil
  }

  func saveCandidate(_ slot: String, for layoutClass: LayoutClass) {
    candidates[layoutClass, default: [:]][slot] = overrides[layoutClass] ?? [:]
    activeCandidate[layoutClass] = slot
    persist()
  }

  func loadCandidate(_ slot: String, for layoutClass: LayoutClass) {
    guard let saved = candidates[layoutClass]?[slot] else { return }
    overrides[layoutClass] = saved.isEmpty ? nil : saved
    activeCandidate[layoutClass] = slot
    persist()
  }

  // MARK: - Hand-off

  /// Valid Swift for the agent to drop into `LayoutSpec.resolve`: a header
  /// recording what the values were tuned against, an apply instruction, and
  /// only the tokens that differ from the resolver, each with its old value.
  func agentBlock(
    for layoutClass: LayoutClass,
    resolved: LayoutSpec,
    stageName: String,
    stageSize: CGSize,
    hostName: String,
    hostSize: CGSize,
    date: Date = Date()
  ) -> String {
    let stamp = date.formatted(date: .numeric, time: .shortened)
    let cls = ".\(layoutClass.rawValue)"
    var lines = [
      "// Joodle Layout Lab · \(stamp)",
      "// Host: \(hostName) (\(Self.formatSize(hostSize))) · Stage: \(stageName) (\(Self.formatSize(stageSize))) · Class: \(cls)",
    ]
    let changed = LayoutToken.allCases.compactMap { token -> (LayoutToken, Double, Double)? in
      guard let value = overrides[layoutClass]?[token] else { return nil }
      let was = Double(resolved[keyPath: token.keyPath])
      return value == was ? nil : (token, value, was)
    }
    guard !changed.isEmpty else {
      lines.append("// No changes for \(cls): the resolver already produces these values.")
      return lines.joined(separator: "\n")
    }
    lines.append(
      "// Apply: in LayoutSpec.resolve(_:), case \(cls), set the tokens below (make `spec` a var if it is still a let). Leave unlisted tokens as they are.")
    lines.append(
      "// Then run JoodleTests/LayoutSpecTests and re-check every \(cls) preset in the Layout Lab.")
    lines.append("case \(cls):")
    let assignments = changed.map { token, value, was in
      ("spec.\(token.swiftFieldName) = \(token.swiftLiteral(value))", token.swiftLiteral(was))
    }
    let width = assignments.map(\.0.count).max() ?? 0
    for (assignment, was) in assignments {
      let padding = String(repeating: " ", count: width - assignment.count)
      lines.append("  \(assignment)\(padding)  // was \(was)")
    }
    return lines.joined(separator: "\n")
  }

  /// Every class's overrides and candidates, for a Share Sheet export when a
  /// sitting tuned more than one class.
  func exportJSON() -> String {
    let payload: [String: Any] = [
      "overrides": Self.encode(overrides),
      "candidates": candidates.reduce(into: [String: [String: [String: Double]]]()) {
        $0[$1.key.rawValue] = $1.value.reduce(into: [:]) { slots, entry in
          slots[entry.key] = Self.encode(entry.value)
        }
      },
    ]
    guard let data = try? JSONSerialization.data(
      withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
      let string = String(data: data, encoding: .utf8)
    else { return "{}" }
    return string
  }

  private static func formatSize(_ size: CGSize) -> String {
    "\(Int(size.width.rounded()))×\(Int(size.height.rounded()))"
  }

  // MARK: - Persistence

  private static func encode(_ byToken: [LayoutToken: Double]) -> [String: Double] {
    byToken.reduce(into: [:]) { $0[$1.key.rawValue] = $1.value }
  }

  private static func encode(_ byClass: [LayoutClass: [LayoutToken: Double]]) -> [String: [String: Double]] {
    byClass.reduce(into: [:]) { $0[$1.key.rawValue] = encode($1.value) }
  }

  private static func decode(_ raw: [String: Double]) -> [LayoutToken: Double] {
    raw.reduce(into: [:]) { result, entry in
      if let token = LayoutToken(rawValue: entry.key) { result[token] = entry.value }
    }
  }

  private func persist() {
    guard let defaults else { return }
    defaults.set(Self.encode(overrides), forKey: overridesKey)
    let rawCandidates = candidates.reduce(into: [String: [String: [String: Double]]]()) {
      $0[$1.key.rawValue] = $1.value.reduce(into: [:]) { slots, entry in
        slots[entry.key] = Self.encode(entry.value)
      }
    }
    defaults.set(rawCandidates, forKey: candidatesKey)
  }

  private func load() {
    guard let defaults else { return }
    if let raw = defaults.dictionary(forKey: overridesKey) as? [String: [String: Double]] {
      overrides = raw.reduce(into: [:]) { result, entry in
        guard let cls = LayoutClass(rawValue: entry.key) else { return }
        let decoded = Self.decode(entry.value)
        if !decoded.isEmpty { result[cls] = decoded }
      }
    }
    if let raw = defaults.dictionary(forKey: candidatesKey) as? [String: [String: [String: Double]]] {
      candidates = raw.reduce(into: [:]) { result, entry in
        guard let cls = LayoutClass(rawValue: entry.key) else { return }
        result[cls] = entry.value.reduce(into: [:]) { slots, slot in
          slots[slot.key] = Self.decode(slot.value)
        }
      }
    }
  }
}
