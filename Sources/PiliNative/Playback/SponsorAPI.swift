import Foundation
import Security

enum SponsorIdentity {
  static func key(_ host: URL) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "PiliNative.Sponsor",
      kSecAttrAccount as String: host.absoluteString,
    ]
  }
  static func set(_ id: String, base: URL) throws {
    guard (16...256).contains(id.utf8.count),
      id.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
          || [45, 95].contains($0)
      })
    else { throw ServiceError("贡献 ID 无效") }
    let q = key(base)
    let value = [kSecValueData as String: Data(id.utf8)]
    let rc = SecItemUpdate(q as CFDictionary, value as CFDictionary)
    if rc == errSecItemNotFound {
      var item = q
      item[kSecValueData as String] = Data(id.utf8)
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
        throw ServiceError("未能保存贡献 ID")
      }
    } else if rc != errSecSuccess {
      throw ServiceError("未能保存贡献 ID")
    }
  }
  static func get(_ base: URL) throws -> String {
    var q = key(base)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecSuccess, let bytes = item as? Data {
      return String(decoding: bytes, as: UTF8.self)
    }
    guard status == errSecItemNotFound else { throw ServiceError("未能读取贡献 ID") }
    var bytes = [UInt8](repeating: 0, count: 16)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw ServiceError("未能建立贡献 ID")
    }
    let id = bytes.map { String(format: "%02x", $0) }.joined()
    try set(id, base: base)
    return id
  }
}
private actor SponsorRuntimeCache {
  static let shared = SponsorRuntimeCache()
  private struct Entry {
    let segments: [SponsorSegment]
    let expiresAt: TimeInterval
  }
  private var cache: [String: Entry] = [:]
  private var sessions: [String: URLSession] = [:]
  private var lastProxy = APIProxy.current()

  func segments(for bvid: String, cid: Int64) -> [SponsorSegment]? {
    let now = ProcessInfo.processInfo.systemUptime
    guard let entry = cache["\(bvid):\(cid)"], entry.expiresAt > now else { return nil }
    return entry.segments
  }

  func store(_ segments: [SponsorSegment], for bvid: String, cid: Int64) {
    let now = ProcessInfo.processInfo.systemUptime
    cache["\(bvid):\(cid)"] = Entry(segments: segments, expiresAt: now + 120)
    if cache.count > 120 {
      cache = cache.filter { $0.value.expiresAt > now }
    }
  }

  func invalidate(bvid: String, cid: Int64) {
    cache.removeValue(forKey: "\(bvid):\(cid)")
  }

  func session(for base: URL) throws -> URLSession {
    let currentProxy = APIProxy.current()
    if currentProxy != lastProxy {
      for s in sessions.values { s.finishTasksAndInvalidate() }
      sessions.removeAll()
      lastProxy = currentProxy
    }
    let key = base.absoluteString
    if let existing = sessions[key] { return existing }
    let config = URLSessionConfiguration.ephemeral
    currentProxy.apply(to: config)
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.httpShouldSetCookies = false
    let delegate = try PrivateServiceDelegate(service: .sponsor, url: base, denyRedirect: false)
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    sessions[key] = session
    if sessions.count > 24 {
      for (k, s) in sessions where k != key {
        s.finishTasksAndInvalidate()
        sessions.removeValue(forKey: k)
        break
      }
    }
    return session
  }
}

struct SponsorAPI {
  let base: URL
  private let useFailoverPool: Bool

  /// Default initializer uses the multi-node SponsorNodeMonitor pool with automatic failover.
  init() throws {
    let primary: String = {
      if let data = UserDefaults.standard.data(forKey: SponsorNodeMonitor.serversKey),
         let decoded = try? JSONDecoder().decode([SponsorServerNode].self, from: data),
         let first = decoded.first(where: \.enabled) ?? decoded.first {
        return first.url
      }
      return UserDefaults.standard.string(forKey: "sponsor.server") ?? SponsorAPIRequest.defaultServer
    }()
    guard let u = SelfHostedServiceURL.parse(primary) else {
      throw ServiceError("请填写有效的 HTTP 或 HTTPS 服务地址")
    }
    base = u
    useFailoverPool = true
  }

  /// Explicit single-server initializer (used for targeted status checks, custom cert setup, or migration).
  init(_ input: String) throws {
    guard let u = SelfHostedServiceURL.parse(input) else {
      throw ServiceError("请填写有效的 HTTP 或 HTTPS 服务地址")
    }
    base = u
    useFailoverPool = false
  }

  private func candidateBases(forWrite: Bool) async -> [URL] {
    guard useFailoverPool else { return [base] }
    let list = await MainActor.run { SponsorNodeMonitor.shared.orderedCandidates(forWrite: forWrite) }
    return list.isEmpty ? [base] : list
  }

  private func requestOnce(
    base targetBase: URL, path: String, method: String = "GET", query: [String: String] = [:],
    body: [String: Any]? = nil, timeout: TimeInterval
  ) async throws -> (Int, Data) {
    let r = try SponsorAPIRequest.make(
      base: targetBase, path: path, method: method, query: query, body: body, timeout: timeout)
    let session = try await SponsorRuntimeCache.shared.session(for: targetBase)
    let clock = ContinuousClock()
    let started = clock.now
    do {
      let (data, resp) = try await session.data(for: r)
      let elapsed = started.duration(to: clock.now)
      let ms = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
      guard let http = resp as? HTTPURLResponse else {
        await MainActor.run {
          SponsorNodeMonitor.shared.recordRuntimeOutcome(url: targetBase, ok: false, latencyMs: ms, error: "响应无效")
        }
        throw ServiceError("空降助手响应无效")
      }
      if http.statusCode == 404 && method == "GET" && ["skipSegments", "portVideo"].contains(path) {
        await MainActor.run {
          SponsorNodeMonitor.shared.recordRuntimeOutcome(url: targetBase, ok: true, latencyMs: ms, httpStatus: 404)
        }
        return (404, Data())
      }
      guard http.statusCode == 200 else {
        await MainActor.run {
          SponsorNodeMonitor.shared.recordRuntimeOutcome(
            url: targetBase, ok: false, latencyMs: ms, httpStatus: http.statusCode,
            error: "HTTP \(http.statusCode)")
        }
        throw ServiceError("空降助手请求失败（\(http.statusCode)）")
      }
      guard data.count <= 2 * 1024 * 1024 else { throw ServiceError("空降助手响应过大") }
      await MainActor.run {
        SponsorNodeMonitor.shared.recordRuntimeOutcome(url: targetBase, ok: true, latencyMs: ms, httpStatus: http.statusCode)
      }
      return (http.statusCode, data)
    } catch {
      if !(error is ServiceError) {
        let elapsed = started.duration(to: clock.now)
        let ms = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
        await MainActor.run {
          SponsorNodeMonitor.shared.recordRuntimeOutcome(
            url: targetBase, ok: false, latencyMs: ms, error: error.localizedDescription)
        }
      }
      throw error
    }
  }

  private func request(
    _ path: String, method: String = "GET", query: [String: String] = [:],
    body: [String: Any]? = nil
  ) async throws -> (Int, Data) {
    let isWrite = method != "GET"
    let candidates = await candidateBases(forWrite: isWrite)
    let perNodeTimeout: TimeInterval = candidates.count > 1 ? 6 : 12
    var lastError: Error = ServiceError("空降助手暂无可用节点")
    for candidate in candidates {
      try Task.checkCancellation()
      do {
        return try await requestOnce(
          base: candidate, path: path, method: method, query: query, body: body,
          timeout: perNodeTimeout)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        lastError = error
        continue
      }
    }
    throw lastError
  }

  func segments(_ bvid: String, _ cid: Int64) async throws -> [SponsorSegment] {
    if useFailoverPool, let cached = await SponsorRuntimeCache.shared.segments(for: bvid, cid: cid) {
      return cached
    }
    let (code, d) = try await request("skipSegments", query: ["videoID": bvid, "cid": String(cid)])
    let result: [SponsorSegment]
    if code == 404 {
      result = []
    } else {
      result = try JSONDecoder().decode([SponsorSegment].self, from: d).filter(\.valid).sorted {
        $0.segment[0] < $1.segment[0]
      }
    }
    if useFailoverPool {
      await SponsorRuntimeCache.shared.store(result, for: bvid, cid: cid)
    }
    return result
  }

  func viewed(_ uuid: String) async throws {
    _ = try await request("viewedVideoSponsorTime", method: "POST", body: ["UUID": uuid])
  }

  func vote(_ uuid: String, type: Int? = nil, category: String? = nil) async throws {
    guard (type == nil) != (category == nil) else { throw ServiceError("投票无效") }
    var q = ["UUID": uuid, "userID": try SponsorIdentity.get(base)]
    q["type"] = type.map(String.init)
    q["category"] = category
    _ = try await request("voteOnSponsorTime", method: "POST", query: q)
  }

  func originVideo(_ source: SponsorSource) async throws -> String? {
    let (code, data) = try await request("portVideo", query: source.lookup)
    if code == 404 { return nil }
    let id = try JSONDecoder().decode(SponsorLinkRecord.self, from: data).ytbID
    guard let id, !id.isEmpty else { return nil }
    guard SponsorSource.validID(id) else { throw ServiceError("服务器返回了无效的原视频编号") }
    return id
  }

  func linkOrigin(_ source: SponsorSource) async throws {
    let (_, data) = try await request(
      "portVideo", method: "POST", body: source.fields(identity: try SponsorIdentity.get(base)))
    guard let uuid = try JSONDecoder().decode(SponsorLinkReceipt.self, from: data).UUID,
      !uuid.isEmpty, uuid.count <= 128
    else { throw ServiceError("未收到绑定回执") }
  }

  func status() async throws {
    do {
      _ = try await requestOnce(base: base, path: "ready", timeout: 8)
      return
    } catch {
      let (_, d) = try await requestOnce(base: base, path: "status/uptime", timeout: 8)
      guard
        Double(String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
          != nil
      else { throw ServiceError("服务器状态无效") }
    }
  }

  struct Stats: Decodable { let viewCount: Int, minutesSaved: Double, segmentCount: Int }
  func stats() async throws -> Stats {
    let (_, d) = try await request(
      "userInfo",
      query: [
        "userID": try SponsorIdentity.get(base),
        "values": #"["viewCount","minutesSaved","segmentCount"]"#,
      ])
    return try JSONDecoder().decode(Stats.self, from: d)
  }

  func publish(bvid: String, cid: Int64, duration: Double, drafts: [SponsorDraft]) async throws
    -> [SponsorSegment]
  {
    let segments = try SponsorDraft.payload(drafts, duration: duration)
    let (_, d) = try await request(
      "skipSegments", method: "POST",
      body: [
        "videoID": bvid, "cid": String(cid), "userID": try SponsorIdentity.get(base),
        "userAgent": "PiliNative/2.2.0.2", "videoDuration": duration,
        "segments": segments,
      ])
    await SponsorRuntimeCache.shared.invalidate(bvid: bvid, cid: cid)
    return try JSONDecoder().decode([SponsorSegment].self, from: d).filter(\.valid)
  }
}
