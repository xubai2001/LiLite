import Foundation

struct ResumePoint: Codable, Sendable {
  let seconds: Double
  let modified: Date
}
/// Where each video was left, saved every few seconds while it plays.
///
/// Kept in its own file, written on a background queue. It used to live in UserDefaults, and every
/// write there (every 8–12 s of playback) told every `@AppStorage` view in the app that defaults
/// had changed: the player page re-rendered as a whole, a 50–70 ms stall each time.
@MainActor enum PlaybackMemory {
  /// Where the points were kept before; read once to move them into the file.
  static let key = "play.resume.points"
  private static let disk = DispatchQueue(label: "PlaybackMemory.disk", qos: .utility)
  private nonisolated static let file: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("resume-points.json")
  }()
  private static var points: [String: ResumePoint] = [:]
  private static var loaded = false
  private static var loading = false
  private static var forgotten = false
  private static var touched = Set<String>()

  /// Preload saved resume points on the background disk queue so opening a video never stalls MainActor.
  static func prewarm() {
    guard !loaded, !loading else { return }
    loading = true
    let legacyData = UserDefaults.standard.data(forKey: key)
    disk.async {
      var diskPoints: [String: ResumePoint]?
      var migratedLegacy = false
      if let data = try? Data(contentsOf: file),
        let saved = try? JSONDecoder().decode([String: ResumePoint].self, from: data)
      {
        diskPoints = saved
      } else if let legacyData,
        let saved = try? JSONDecoder().decode([String: ResumePoint].self, from: legacyData)
      {
        diskPoints = saved
        migratedLegacy = true
      }
      let loadedPoints = diskPoints
      let didMigrate = migratedLegacy
      Task { @MainActor in
        loading = false
        guard !forgotten else {
          loaded = true
          return
        }
        loaded = true
        if let loadedPoints {
          for (k, v) in loadedPoints where !touched.contains(k) {
            points[k] = v
          }
          if didMigrate {
            save(points)
            UserDefaults.standard.removeObject(forKey: key)
          } else if !touched.isEmpty {
            save(points)
          }
        }
      }
    }
  }
  private static func save(_ snapshot: [String: ResumePoint]) {
    disk.async {
      guard let data = try? JSONEncoder().encode(snapshot) else { return }
      try? FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? data.write(to: file, options: .atomic)
    }
  }
  static func id(_ cid: Int64, account: String?) -> String { "\(account ?? "guest"):\(cid)" }
  static func forgetStoredPoints() {
    forgotten = true
    loaded = true
    points.removeAll()
    touched.removeAll()
    UserDefaults.standard.removeObject(forKey: key)
    disk.async { try? FileManager.default.removeItem(at: file) }
  }
  static func read(_ key: String) -> Double {
    prewarm()
    return enabled ? points[key]?.seconds ?? 0 : 0
  }
  static var enabled: Bool {
    UserDefaults.standard.object(forKey: "play.remember") as? Bool ?? true
  }
  static func store(_ id: String, seconds: Double, duration: Double) {
    guard enabled, seconds.isFinite, duration.isFinite, duration > 0, seconds >= 2 else { return }
    prewarm()
    forgotten = false
    touched.insert(id)
    if seconds > duration - 4 {
      points[id] = nil
    } else {
      points[id] = .init(seconds: seconds, modified: .now)
    }
    if points.count > 600 {
      for p in points.sorted(by: { $0.value.modified < $1.value.modified }).prefix(60) {
        points[p.key] = nil
      }
    }
    if loaded { save(points) }
  }
}
