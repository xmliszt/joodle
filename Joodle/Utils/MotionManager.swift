//
//  MotionManager.swift
//  Joodle
//
//  Created by Claude on 2025.
//

import CoreMotion
import SwiftUI

/// Manages device motion data for gyroscope-based UI effects
/// Thread-safe singleton that provides device roll angle for liquid level tilting
@MainActor
final class MotionManager: ObservableObject {
  static let shared = MotionManager()

  private let motionManager = CMMotionManager()
  private var referenceCount = 0
  private var streamID = UUID()
  private(set) var samples = GravitySamples()

  func requestFreshGravity() -> TimeInterval {
    samples.request(at: ProcessInfo.processInfo.systemUptime)
  }

  /// Device tilt angle based on gravity's X component in radians (-π/2 to π/2)
  /// Uses asin(gravity.x) for stable readings independent of forward/backward pitch
  /// No discontinuities - works smoothly at all orientations including landscape and upside-down
  /// Positive = tilted right, Negative = tilted left
  @Published private(set) var tiltAngle: Double = 0.0

  /// Whether motion updates are currently active
  @Published private(set) var isActive: Bool = false

  /// Raw gravity direction components (device space, each in -1...1).
  /// `gravityX` is positive when the device is tilted right; `gravityY` is
  /// positive toward the top of the device. Consumers map these into screen
  /// space (screen-down ≈ `(gravityX, -gravityY)`) to drive liquid physics.
  @Published private(set) var gravityX: Double = 0.0
  @Published private(set) var gravityY: Double = -1.0
  @Published private(set) var gravityZ: Double = 0.0

  /// Magnitude of user-induced acceleration in Gs (gravity removed), lightly
  /// smoothed. Spikes when the device is shaken; used to trigger liquid splashes.
  @Published private(set) var shakeMagnitude: Double = 0.0

  /// Smoothing factor for tilt updates (0-1, lower = smoother)
  private let smoothingFactor: Double = 0.15

  /// Lighter smoothing for the gravity vector so liquid stays responsive to tilt
  private let gravitySmoothingFactor: Double = 0.3

  // Publish dead-bands: a smoothed value is only re-published when the update
  // moves it by more than its band. Without one, the smoothing keeps absorbing
  // sensor noise on a perfectly still device and every observer re-renders at
  // the motion update rate forever. Freezing inside the band leaves at most
  // `band / smoothingFactor` of residual error (≈0.4° of tilt) — invisible, and
  // far below every consumer threshold (liquid wake at 0.02 G, shake at 1.8 G).
  private let tiltPublishBand: Double = 0.001
  private let gravityPublishBand: Double = 0.001
  private let shakePublishBand: Double = 0.01

  private init() {}

  /// Start receiving motion updates
  /// Uses reference counting to allow multiple views to share the manager
  func startUpdates() {
    referenceCount += 1

    guard referenceCount == 1 else { return }
    guard motionManager.isDeviceMotionAvailable else {
      print("MotionManager: Device motion not available")
      return
    }

    let stream = streamID
    motionManager.startDeviceMotionUpdates(
      using: .xArbitraryZVertical,
      to: .main
    ) { [weak self] motion, error in
      guard let self = self, let motion = motion else {
        if let error = error {
          print("MotionManager error: \(error.localizedDescription)")
        }
        return
      }

      Task { @MainActor in
        guard self.streamID == stream else { return }
        self.processMotionUpdate(motion)
      }
    }

    isActive = true
  }

  /// Stop receiving motion updates
  /// Only actually stops when all references are released
  func stopUpdates() {
    referenceCount = max(0, referenceCount - 1)

    guard referenceCount == 0 else { return }

    motionManager.stopDeviceMotionUpdates()
    streamID = UUID()
    samples = GravitySamples()
    isActive = false
  }

  /// Process incoming motion data with smoothing
  /// Uses gravity vector for stable tilt detection independent of forward/backward pitch
  private func processMotionUpdate(_ motion: CMDeviceMotion) {
    let gravity = motion.gravity
    receiveGravity(gravity, timestamp: motion.timestamp)

    // Calculate tilt angle using asin(gravity.x)
    // gravity.x directly measures left-right tilt:
    // - 0 when device has no left-right tilt (portrait or upside-down)
    // - 1 when tilted 90° right (landscape, right edge down)
    // - -1 when tilted 90° left (landscape, left edge down)
    //
    // Using asin() converts this to an angle (-π/2 to π/2):
    // - No discontinuities at any orientation
    // - Independent of forward/backward pitch (gravity.z doesn't affect gravity.x)
    // - Works smoothly through landscape and upside-down orientations
    let clampedGravityX = max(-1.0, min(1.0, gravity.x))
    let newTiltAngle = asin(clampedGravityX)

    // Apply exponential smoothing for fluid motion
    let smoothedTilt = tiltAngle + (newTiltAngle - tiltAngle) * smoothingFactor
    if abs(smoothedTilt - tiltAngle) > tiltPublishBand {
      tiltAngle = smoothedTilt
    }

    // Smoothed gravity vector for liquid physics
    let smoothedGravityX = gravityX + (gravity.x - gravityX) * gravitySmoothingFactor
    if abs(smoothedGravityX - gravityX) > gravityPublishBand {
      gravityX = smoothedGravityX
    }
    let smoothedGravityY = gravityY + (gravity.y - gravityY) * gravitySmoothingFactor
    if abs(smoothedGravityY - gravityY) > gravityPublishBand {
      gravityY = smoothedGravityY
    }

    let smoothedGravityZ = gravityZ + (gravity.z - gravityZ) * gravitySmoothingFactor
    if abs(smoothedGravityZ - gravityZ) > gravityPublishBand {
      gravityZ = smoothedGravityZ
    }

    // User acceleration magnitude (gravity already removed by CoreMotion)
    let userAcceleration = motion.userAcceleration
    let magnitude = sqrt(
      userAcceleration.x * userAcceleration.x
        + userAcceleration.y * userAcceleration.y
        + userAcceleration.z * userAcceleration.z
    )
    let smoothedShake = shakeMagnitude + (magnitude - shakeMagnitude) * 0.5
    if abs(smoothedShake - shakeMagnitude) > shakePublishBand {
      shakeMagnitude = smoothedShake
    }
  }

  private func receiveGravity(_ gravity: CMAcceleration, timestamp: TimeInterval) {
    if samples.receive(gravity, at: timestamp, smoothing: gravitySmoothingFactor) {
      objectWillChange.send()
    }
  }

  /// Reset motion values to neutral
  func reset() {
    tiltAngle = 0.0
    gravityX = 0.0
    gravityY = -1.0
    gravityZ = 0.0
    shakeMagnitude = 0.0
  }

  deinit {
    motionManager.stopDeviceMotionUpdates()
  }
}

struct GravitySamples {
  private var requestedAt: TimeInterval?
  private var latest: (timestamp: TimeInterval, value: CMAcceleration)?

  mutating func request(at time: TimeInterval) -> TimeInterval {
    requestedAt = time
    return time
  }

  func gravity(since start: TimeInterval) -> CMAcceleration? {
    guard let latest, latest.timestamp >= start else { return nil }
    return latest.value
  }

  mutating func receive(_ gravity: CMAcceleration, at time: TimeInterval, smoothing: Double) -> Bool {
    guard gravity.x.isFinite, gravity.y.isFinite, gravity.z.isFinite,
          gravity.x != 0 || gravity.y != 0 || gravity.z != 0,
          time.isFinite, time > (latest?.timestamp ?? 0) else { return false }
    let requested = time >= (requestedAt ?? .infinity)
    guard let previous = latest?.value, !requested else {
      if requested { requestedAt = nil }
      latest = (time, gravity)
      return true
    }
    latest = (time, CMAcceleration(
      x: previous.x + smoothing * (gravity.x - previous.x),
      y: previous.y + smoothing * (gravity.y - previous.y),
      z: previous.z + smoothing * (gravity.z - previous.z)))
    return false
  }
}
